import fs from 'node:fs';
const LOG = 'D:\\Coding\\fgo-next\\debug\\interlude_watch.log';
const STOP = 'D:\\Coding\\fgo-next\\debug\\STOP_INTERLUDE';
if (!fs.existsSync(LOG)) process.exit(1);
let pos = fs.statSync(LOG).size;
const seen = Date.now();
console.log('watching from byte', pos, 'at', new Date(seen).toISOString());
const timer = setInterval(() => {
  try {
    const size = fs.statSync(LOG).size;
    if (size <= pos) return;
    const buf = fs.readFileSync(LOG);
    const chunk = buf.subarray(pos, size).toString('utf8');
    pos = size;
    for (const line of chunk.split('\n')) {
      if (line.includes('扫描页0') || line.includes('扫描页 0')) {
        console.log('LIST REACHED:', line);
        fs.writeFileSync(STOP, 'stop');
        clearInterval(timer);
        setTimeout(() => process.exit(0), 300);
        return;
      }
    }
  } catch (e) {
    console.log('err', e.message);
  }
}, 1000);