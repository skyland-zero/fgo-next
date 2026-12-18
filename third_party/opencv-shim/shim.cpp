// automation_opencv_shim: Zig -> OpenCV 模板匹配 extern "C" 边界。
//
// 由 build_opencv_shim.ps1 构建（OpenCV 5.1.0 只链 core+imgproc，去掉
// IPP/OpenCL/FFMPEG，CPU 分发只留 AVX2，静态 CRT，动态链接进本 DLL）。
// 本文件随项目源码编译，产物 DLL 约 5.4 MB（官方全量 opencv_world 为 79.5 MB）。
//
// ABI（Zig 侧 framework/vision/opencv_shim.zig，extern "C" 固定约定）：
//   void* ocv_create(const unsigned char* rgba, int w, int h, int threads)
//       内部 cvtColor RGBA->RGB 并持有；threads=0 用 OpenCV 默认线程数
//   int ocv_update(void* handle, const unsigned char* rgba, int w, int h)
//       复用已有 Hay 的 RGB 缓冲写入新帧（ABI v3）
//   int ocv_match(void* handle, const unsigned char* templRgba, int tw, int th,
//                 int rx, int ry, int rw, int rh,
//                 double* outScore, int* outX, int* outY)
//       templRgba 以 alpha>127 为掩膜；全透明/全不透明走无掩膜路径。旧兼容入口
//   void* ocv_tmpl_create(const unsigned char* rgb, const unsigned char* mask,
//                         int tw, int th)
//       模板预处理一次（RGB + mask），返回不透明句柄（ABI v3）
//   void ocv_tmpl_destroy(void* tmpl)
//   int ocv_match_tmpl(void* handle, void* tmpl, int rx, int ry, int rw, int rh,
//                      double* outScore, int* outX, int* outY)
//   int ocv_count_components(void* handle, void* tmpl, int rx, int ry, int rw, int rh,
//                            double threshold, int* outCount)
//       一次 matchTemplate 求整区结果矩阵，统计 finite(v) < threshold 的 4-连通域数（ABI v4）
//   int ocv_resize(const unsigned char* rgba, int w, int h,
//                  int nw, int nh, unsigned char* out)
//   int ocv_resize_flipped(const unsigned char* rgba, int w, int h,
//                          int nw, int nh, unsigned char* out)
//       输入为倒置源帧；缩放后原地翻转目标行，输出等价于 flipRows+resize（ABI v5）
//   int ocv_crop(const unsigned char* rgba, int w, int h,
//                int x, int y, int cw, int ch, unsigned char* out)
//   int ocv_abi_version()
//   int ocv_set_threads(int threads)   // ABI v6：启动即设全局 OpenCV 线程数
//   void ocv_destroy(void* handle)
#include <opencv2/imgproc.hpp>
#include <algorithm>
#include <cstdint>
#include <cmath>
#include <cstring>
#include <vector>

struct Hay { cv::Mat img3; };
struct Tmpl { cv::Mat img3; cv::Mat mask; };

static int findMinFinite(const cv::Mat& result, int rx, int ry,
                         double* outScore, int* outX, int* outY) {
    // 手写扫描最小并跳过 NaN/Inf：窗口能量为 0 时结果可能为 NaN，
    // cv::minMaxLoc 在含 NaN 时会漏掉真实最小值（2026-12-13 基准发现）。
    double minVal = 1e300;
    int minX = 0, minY = 0;
    for (int y = 0; y < result.rows; ++y) {
        const float* row = result.ptr<float>(y);
        for (int x = 0; x < result.cols; ++x) {
            float v = row[x];
            if (!std::isfinite(v)) continue;
            if ((double)v < minVal) { minVal = v; minX = x; minY = y; }
        }
    }
    *outScore = minVal;
    *outX = rx + minX;
    *outY = ry + minY;
    return 0;
}

extern "C" {

int ocv_abi_version() { return 7; }

// 在首次 resize/匹配前就把 OpenCV 全局线程数设好：默认 12 线程的并行 backend
// 一旦在 ocv_create 之前被 resize 触发就会常驻一批空闲 worker；调用方 load 后
// 立刻调用本函数（ABI v6）即可避免。
int ocv_set_threads(int threads) {
    cv::setNumThreads(threads);
    return 0;
}

int ocv_update(void* handle, const unsigned char* rgba, int w, int h) {
    if (handle == nullptr || rgba == nullptr || w <= 0 || h <= 0) return 1;
    Hay* hay = static_cast<Hay*>(handle);
    cv::Mat m4(h, w, CV_8UC4, const_cast<unsigned char*>(rgba));
    cv::cvtColor(m4, hay->img3, cv::COLOR_RGBA2RGB);
    return 0;
}

void* ocv_create(const unsigned char* rgba, int w, int h, int threads) {
    if (threads > 0) cv::setNumThreads(threads);
    Hay* hay = new Hay();
    if (ocv_update(hay, rgba, w, h) != 0) { delete hay; return nullptr; }
    return hay;
}

void* ocv_tmpl_create(const unsigned char* rgb, const unsigned char* mask, int tw, int th) {
    if (rgb == nullptr || mask == nullptr || tw <= 0 || th <= 0) return nullptr;
    Tmpl* t = new Tmpl();
    cv::Mat src(th, tw, CV_8UC3, const_cast<unsigned char*>(rgb));
    src.copyTo(t->img3);
    const size_t n = (size_t)tw * (size_t)th;
    size_t on = 0;
    for (size_t i = 0; i < n; ++i) if (mask[i] != 0) ++on;
    if (on == 0) { delete t; return nullptr; }
    if (on < n) {
        t->mask.create(th, tw, CV_8UC1);
        for (int y = 0; y < th; ++y) {
            unsigned char* row = t->mask.ptr<unsigned char>(y);
            for (int x = 0; x < tw; ++x)
                row[x] = mask[(size_t)y * tw + x] != 0 ? 255 : 0;
        }
    }
    return t;
}

void ocv_tmpl_destroy(void* handle) {
    delete static_cast<Tmpl*>(handle);
}

int ocv_match_tmpl(void* handle, void* tmpl_handle, int rx, int ry, int rw, int rh,
                   double* outScore, int* outX, int* outY) {
    if (handle == nullptr || tmpl_handle == nullptr || outScore == nullptr ||
        outX == nullptr || outY == nullptr) return 1;
    Hay* hay = static_cast<Hay*>(handle);
    Tmpl* t = static_cast<Tmpl*>(tmpl_handle);
    if (rx < 0 || ry < 0 || rw <= 0 || rh <= 0 ||
        rx + rw > hay->img3.cols || ry + rh > hay->img3.rows ||
        t->img3.cols > rw || t->img3.rows > rh) return 2;
    cv::Mat roi = hay->img3(cv::Rect(rx, ry, rw, rh));
    cv::Mat result;
    if (t->mask.empty()) cv::matchTemplate(roi, t->img3, result, cv::TM_SQDIFF_NORMED);
    else cv::matchTemplate(roi, t->img3, result, cv::TM_SQDIFF_NORMED, t->mask);
    return findMinFinite(result, rx, ry, outScore, outX, outY);
}

int ocv_count_components(void* handle, void* tmpl_handle, int rx, int ry, int rw, int rh,
                         double threshold, int* outCount) {
    if (handle == nullptr || tmpl_handle == nullptr || outCount == nullptr) return 1;
    Hay* hay = static_cast<Hay*>(handle);
    Tmpl* t = static_cast<Tmpl*>(tmpl_handle);
    if (rx < 0 || ry < 0 || rw <= 0 || rh <= 0 ||
        rx + rw > hay->img3.cols || ry + rh > hay->img3.rows ||
        t->img3.cols > rw || t->img3.rows > rh) return 2;
    cv::Mat roi = hay->img3(cv::Rect(rx, ry, rw, rh));
    cv::Mat result;
    if (t->mask.empty()) cv::matchTemplate(roi, t->img3, result, cv::TM_SQDIFF_NORMED);
    else cv::matchTemplate(roi, t->img3, result, cv::TM_SQDIFF_NORMED, t->mask);
    const int gw = result.cols, gh = result.rows;
    if (gw <= 0 || gh <= 0) { *outCount = 0; return 0; }
    const size_t total = (size_t)gw * (size_t)gh;
    std::vector<uint8_t> on(total, 0);
    for (int y = 0; y < gh; ++y) {
        const float* row = result.ptr<float>(y);
        for (int x = 0; x < gw; ++x) {
            const float v = row[x];
            if (std::isfinite(v) && (double)v < threshold) on[(size_t)y * gw + x] = 1;
        }
    }
    int count = 0;
    std::vector<int> stack;
    for (int start = 0; start < (int)total; ++start) {
        if (!on[start]) continue;
        ++count;
        on[start] = 0;
        stack.push_back(start);
        while (!stack.empty()) {
            const int cur = stack.back();
            stack.pop_back();
            const int cx = cur % gw;
            const int cy = cur / gw;
            if (cx + 1 < gw) { const int ni = cur + 1; if (on[ni]) { on[ni] = 0; stack.push_back(ni); } }
            if (cx > 0) { const int ni = cur - 1; if (on[ni]) { on[ni] = 0; stack.push_back(ni); } }
            if (cy + 1 < gh) { const int ni = cur + gw; if (on[ni]) { on[ni] = 0; stack.push_back(ni); } }
            if (cy > 0) { const int ni = cur - gw; if (on[ni]) { on[ni] = 0; stack.push_back(ni); } }
        }
    }
    *outCount = count;
    return 0;
}

int ocv_match_all(void* handle, void* tmpl_handle, int rx, int ry, int rw, int rh,
                  double threshold, int max_count,
                  double* outScores, int* outX, int* outY, int* outCount) {
    if (outCount) *outCount = 0;
    if (handle == nullptr || tmpl_handle == nullptr || outCount == nullptr) return 1;
    if (max_count < 0 || max_count > 256) return 2;
    if (max_count > 0 && (outScores == nullptr || outX == nullptr || outY == nullptr)) return 1;
    if (!(threshold > 0.0) || !std::isfinite(threshold)) return 2;
    Hay* hay = static_cast<Hay*>(handle);
    Tmpl* t = static_cast<Tmpl*>(tmpl_handle);
    if (rx < 0 || ry < 0 || rw <= 0 || rh <= 0 ||
        rx + rw > hay->img3.cols || ry + rh > hay->img3.rows ||
        t->img3.cols > rw || t->img3.rows > rh) return 2;
    if (max_count == 0) return 0;
    cv::Mat roi = hay->img3(cv::Rect(rx, ry, rw, rh));
    cv::Mat result;
    if (t->mask.empty()) cv::matchTemplate(roi, t->img3, result, cv::TM_SQDIFF_NORMED);
    else cv::matchTemplate(roi, t->img3, result, cv::TM_SQDIFF_NORMED, t->mask);
    struct Cand { float v; int x; int y; };
    std::vector<Cand> cands;
    for (int y = 0; y < result.rows; ++y) {
        const float* row = result.ptr<float>(y);
        for (int x = 0; x < result.cols; ++x) {
            const float v = row[x];
            if (std::isfinite(v) && (double)v < threshold) cands.push_back({v, x, y});
        }
    }
    std::stable_sort(cands.begin(), cands.end(), [](const Cand& a, const Cand& b) {
        if (a.v != b.v) return a.v < b.v;
        if (a.y != b.y) return a.y < b.y;
        return a.x < b.x;
    });
    std::vector<Cand> chosen;
    chosen.reserve((size_t)max_count);
    const int tw = t->img3.cols, th = t->img3.rows;
    for (const Cand& c : cands) {
        bool overlap = false;
        for (const Cand& s : chosen) {
            if (std::abs(c.x - s.x) < tw && std::abs(c.y - s.y) < th) { overlap = true; break; }
        }
        if (overlap) continue;
        chosen.push_back(c);
        if ((int)chosen.size() >= max_count) break;
    }
    std::sort(chosen.begin(), chosen.end(), [](const Cand& a, const Cand& b) {
        if (a.y != b.y) return a.y < b.y;
        return a.x < b.x;
    });
    for (size_t i = 0; i < chosen.size(); ++i) {
        outScores[i] = (double)chosen[i].v;
        outX[i] = rx + chosen[i].x;
        outY[i] = ry + chosen[i].y;
    }
    *outCount = (int)chosen.size();
    return 0;
}

int ocv_match(void* handle, const unsigned char* templRgba, int tw, int th,
              int rx, int ry, int rw, int rh, double* outScore, int* outX, int* outY) {
    if (handle == nullptr || templRgba == nullptr) return 1;
    Hay* hay = static_cast<Hay*>(handle);
    cv::Mat t4(th, tw, CV_8UC4, const_cast<unsigned char*>(templRgba));
    cv::Mat t3;
    cv::cvtColor(t4, t3, cv::COLOR_RGBA2RGB);
    cv::Mat mask(th, tw, CV_8UC1);
    int maskN = 0;
    for (int y = 0; y < th; ++y)
        for (int x = 0; x < tw; ++x) {
            bool on = templRgba[((size_t)y * tw + x) * 4 + 3] > 127;
            mask.at<uint8_t>(y, x) = on ? 255 : 0;
            maskN += on ? 1 : 0;
        }
    cv::Mat useMask = (maskN == tw * th) ? cv::Mat() : mask;
    cv::Mat roi = hay->img3(cv::Rect(rx, ry, rw, rh));
    cv::Mat result;
    cv::matchTemplate(roi, t3, result, cv::TM_SQDIFF_NORMED, useMask);
    return findMinFinite(result, rx, ry, outScore, outX, outY);
}

int ocv_resize(const unsigned char* rgba, int w, int h, int nw, int nh,
               unsigned char* out) {
    if (rgba == nullptr || out == nullptr || w <= 0 || h <= 0 || nw <= 0 || nh <= 0) return 1;
    if (w == nw && h == nh) {
        if (rgba != out) std::memcpy(out, rgba, (size_t)w * (size_t)h * 4);
        return 0;
    }
    cv::Mat src(h, w, CV_8UC4, const_cast<unsigned char*>(rgba));
    cv::Mat dst(nh, nw, CV_8UC4, out);
    cv::resize(src, dst, dst.size(), 0, 0, cv::INTER_CUBIC);
    return 0;
}

static void swapRowsInPlace(unsigned char* buf, int w, int h) {
    const size_t row_bytes = (size_t)w * 4;
    unsigned char tmp[4096];
    for (int y = 0; y < h / 2; ++y) {
        unsigned char* a = buf + (size_t)y * row_bytes;
        unsigned char* b = buf + (size_t)(h - 1 - y) * row_bytes;
        size_t off = 0;
        while (off < row_bytes) {
            const size_t chunk = (row_bytes - off) < sizeof(tmp) ? (row_bytes - off) : sizeof(tmp);
            std::memcpy(tmp, a + off, chunk);
            std::memcpy(a + off, b + off, chunk);
            std::memcpy(b + off, tmp, chunk);
            off += chunk;
        }
    }
}

// 输入是设备原始倒置帧（MuMu capture_display 为 bottom-up）：同尺寸直接按行逆序拷贝，
// 否则直接缩放后翻转目标行，避免先复制/翻转 14.7 MB 全分辨率源帧；输出与 flipRows + ocv_resize 等价。
int ocv_resize_flipped(const unsigned char* rgba, int w, int h, int nw, int nh,
                       unsigned char* out) {
    if (rgba == nullptr || out == nullptr || w <= 0 || h <= 0 || nw <= 0 || nh <= 0) return 1;
    if (w == nw && h == nh) {
        if (rgba == out) {
            swapRowsInPlace(out, nw, nh);
            return 0;
        }
        const size_t row_bytes = (size_t)nw * 4;
        for (int y = 0; y < nh; ++y) {
            std::memcpy(out + (size_t)y * row_bytes,
                        rgba + (size_t)(h - 1 - y) * row_bytes,
                        row_bytes);
        }
        return 0;
    }
    cv::Mat src(h, w, CV_8UC4, const_cast<unsigned char*>(rgba));
    cv::Mat dst(nh, nw, CV_8UC4, out);
    cv::resize(src, dst, dst.size(), 0, 0, cv::INTER_CUBIC);
    swapRowsInPlace(out, nw, nh);
    return 0;
}

int ocv_crop(const unsigned char* rgba, int w, int h, int x, int y, int cw, int ch,
             unsigned char* out) {
    if (rgba == nullptr || out == nullptr || w <= 0 || h <= 0 || cw <= 0 || ch <= 0) return 1;
    if (x < 0 || y < 0 || x + cw > w || y + ch > h) return 2;
    cv::Mat src(h, w, CV_8UC4, const_cast<unsigned char*>(rgba));
    cv::Mat dst(ch, cw, CV_8UC4, out);
    src(cv::Rect(x, y, cw, ch)).copyTo(dst);
    return 0;
}

void ocv_destroy(void* handle) { delete static_cast<Hay*>(handle); }

}  // extern "C"
