// fgo_opencv_shim: Zig -> OpenCV 模板匹配的 extern "C" 边界。
//
// 裁剪构建（见 build_opencv_shim.ps1）：OpenCV 5.1.0 只编 core+imgproc，
// 关 IPP/OpenCL/FFMPEG，CPU 派发只留 AVX2，静态 CRT，静态链接进本 DLL 后
// 链接器死代码剥离，最终 DLL 约 5.4 MB（官方全量 opencv_world 为 79.5 MB）。
//
// ABI（Zig 侧见 src/opencv_shim.zig，extern "C" 固定约定）：
//   void* ocv_create(const unsigned char* rgba, int w, int h, int threads)
//       内部 cvtColor RGBA->RGB 并持有副本；threads=0 用 OpenCV 默认线程数。
//   int ocv_match(void* handle, const unsigned char* templRgba, int tw, int th,
//                 int rx, int ry, int rw, int rh,
//                 double* outScore, int* outX, int* outY)
//       templRgba 的 alpha>127 为掩膜（全掩膜时走无掩膜路径，结果一致）；
//       返回 0 成功、非 0 失败。score 为 TM_SQDIFF_NORMED（越小越像）。
//   int ocv_resize(const unsigned char* rgba, int w, int h,
//                  int nw, int nh, unsigned char* out)
//       4 通道 RGBA 双三次缩放（INTER_CUBIC，与 FGO-py cv2.resize 同口径）。
//   int ocv_crop(const unsigned char* rgba, int w, int h,
//                int x, int y, int cw, int ch, unsigned char* out)
//       4 通道 RGBA 矩形裁剪（调用方保证 x/y/cw/ch 在界内）。
//   int ocv_abi_version()
//       当前 ABI 版本（新增导出时递增，供 Zig 侧判断能力）。
//   void ocv_destroy(void* handle)
//
#include <opencv2/imgproc.hpp>
#include <cstdint>
#include <cmath>

struct Hay { cv::Mat img3; };

extern "C" {

int ocv_abi_version() { return 2; }

void* ocv_create(const unsigned char* rgba, int w, int h, int threads) {
    if (threads > 0) cv::setNumThreads(threads);
    Hay* hay = new Hay();
    cv::Mat m4(h, w, CV_8UC4, const_cast<unsigned char*>(rgba));
    cv::cvtColor(m4, hay->img3, cv::COLOR_RGBA2RGB);
    return hay;
}

int ocv_match(void* handle, const unsigned char* templRgba, int tw, int th,
              int rx, int ry, int rw, int rh, double* outScore, int* outX, int* outY) {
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
    // 手写扫描替代 minMaxLoc：结果矩阵可能含 NaN（窗口能量为 0 时 0/0），
    // minMaxLoc 在含 NaN 时会漏掉真实最小值（官方/裁剪两版均复现，
    // 见 2026-12-13 基准诊断）。与 MaaFramework TemplateMatcher.cpp 相同处理。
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

int ocv_resize(const unsigned char* rgba, int w, int h, int nw, int nh,
               unsigned char* out) {
    if (rgba == nullptr || out == nullptr || w <= 0 || h <= 0 || nw <= 0 || nh <= 0) return 1;
    cv::Mat src(h, w, CV_8UC4, const_cast<unsigned char*>(rgba));
    cv::Mat dst(nh, nw, CV_8UC4, out);
    cv::resize(src, dst, dst.size(), 0, 0, cv::INTER_CUBIC);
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
