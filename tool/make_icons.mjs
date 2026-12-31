// Значки приложения из векторного знака «Метель». Источник координат: lib/ui/metel.dart.
//   node tool/make_icons.mjs <папка с node_modules/playwright-core> <chrome-headless-shell>
// Готовые файлы лежат в репозитории, для сборки приложения этот сценарий не нужен.
import { createRequire } from 'node:module';
import { mkdirSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';

const root = join(dirname(fileURLToPath(import.meta.url)), '..');
const [lib, chrome] = process.argv.slice(2);
const source = readFileSync(join(root, 'lib/ui/metel.dart'), 'utf8');
const shape = (name) => {
  const found = source.match(new RegExp(`${name} =\\s*svgPath\\(((?:\\s*'[^']*')+)\\)`));
  return [...found[1].matchAll(/'([^']*)'/g)].map((part) => part[1]).join('');
};
const [head, bolt, ears, eyes, pupils, nose, cheeks] = ['_head', '_bolt', '_ears', '_eyes', '_pupils', '_nose', '_cheeks'].map(shape);
const save = (name, data) => { const path = join(root, name); mkdirSync(dirname(path), { recursive: true }); writeFileSync(path, data); };

// ---------- векторные рисунки Android ----------
const gradient = (y1, y2, stops) => `
            <aapt:attr name="android:fillColor">
                <gradient android:type="linear" android:startX="0" android:startY="${y1}" android:endX="0" android:endY="${y2}">
${stops.map(([offset, color]) => `                    <item android:offset="${offset}" android:color="#FF${color}" />`).join('\n')}
                </gradient>
            </aapt:attr>`;
const area = (data, fill) => (fill.startsWith('#')
  ? `        <path android:pathData="${data}" android:fillColor="${fill}" />`
  : `        <path android:pathData="${data}">${fill}\n        </path>`);
// Знак 382×331 вписан в безопасный круг адаптивного значка диаметром 66 из 108.
const scale = 58 / 382;
const place = `android:scaleX="${scale.toFixed(5)}" android:scaleY="${scale.toFixed(5)}" android:translateX="${(54 - 256 * scale).toFixed(3)}" android:translateY="${(54 - 262 * scale).toFixed(3)}"`;
const vector = (size, box, body, extra = '') => `<?xml version="1.0" encoding="utf-8"?>
<!-- Создано tool/make_icons.mjs из того же рисунка, что и знак в приложении. -->
<vector xmlns:android="http://schemas.android.com/apk/res/android"${extra}
    android:width="${size}dp"
    android:height="${size}dp"
    android:viewportWidth="${box}"
    android:viewportHeight="${box}">
${body}
</vector>
`;
save('android/app/src/main/res/drawable/ic_launcher_foreground.xml', vector(108, 108, `    <group ${place}>
${area(head, gradient(101, 432, [[0, 'FFFFFF'], [0.5, 'F2F9FF'], [0.72, 'C9EDFF'], [0.88, '87DAFF'], [1, '3CC8FC']]))}
${area(bolt, gradient(140, 250, [[0, '0045F6'], [0.55, '0084FF'], [1, '0CCBFF']]))}
${area(ears, gradient(136, 209, [[0, '0533E8'], [1, '003EF4']]))}
${area(eyes, '#FF010C32')}
${area(pupils, '#FF0EE0FF')}
${area(nose, '#FF010B2C')}
${area(cheeks, gradient(324, 348, [[0, '1F8BFF'], [1, '4CB7FF']]))}
    </group>`, '\n    xmlns:aapt="http://schemas.android.com/aapt"'));
// Одноцветный знак для уведомления и тематических значков: глаза, уши и молния прорезаны.
const flat = 22 / 382;
save('android/app/src/main/res/drawable/ic_mark.xml', vector(24, 24, `    <group android:scaleX="${flat.toFixed(5)}" android:scaleY="${flat.toFixed(5)}" android:translateX="${(12 - 256 * flat).toFixed(3)}" android:translateY="${(12 - 266 * flat).toFixed(3)}">
        <path android:pathData="${head} ${bolt} ${ears} ${eyes}" android:fillColor="#FFFFFFFF" android:fillType="evenOdd" />
    </group>`));

// ---------- растровые значки ----------
const stops = (list) => list.map(([offset, color]) => `<stop offset="${offset}" stop-color="#${color}"/>`).join('');
const linear = (id, y1, y2, list) => `<linearGradient id="${id}" x1="0" y1="${y1}" x2="0" y2="${y2}" gradientUnits="userSpaceOnUse">${stops(list)}</linearGradient>`;
const svg = (size, { round = 0.24, grey = false, dot = '' } = {}) => `<svg xmlns="http://www.w3.org/2000/svg" width="${size}" height="${size}" viewBox="32 42 448 448"><defs>
${linear('f', 101, 432, [[0, 'fff'], [0.5, 'f2f9ff'], [0.72, 'c9edff'], [0.88, '87daff'], [1, '3cc8fc']])}${linear('b', 140, 250, [[0, '0045f6'], [0.55, '0084ff'], [1, '0ccbff']])}
${linear('e', 136, 209, [[0, '0533e8'], [1, '003ef4']])}${linear('c', 324, 348, [[0, '1f8bff'], [1, '4cb7ff']])}<clipPath id="h"><path d="${head}"/></clipPath>
<filter id="g"><feColorMatrix type="saturate" values="0"/><feComponentTransfer><feFuncR type="linear" slope=".72"/><feFuncG type="linear" slope=".72"/><feFuncB type="linear" slope=".74"/></feComponentTransfer></filter></defs>
<rect x="32" y="42" width="448" height="448" rx="${448 * round}" fill="#000"/><g${grey ? ' filter="url(#g)"' : ''}><g clip-path="url(#h)"><rect x="60" y="95" width="392" height="342" fill="url(#f)"/><path d="${bolt}" fill="url(#b)"/></g>
<path d="${ears}" fill="url(#e)"/><path d="${eyes}" fill="#010c32"/><path d="${pupils}" fill="#0ee0ff"/><path d="${nose}" fill="#010b2c"/><path d="${cheeks}" fill="url(#c)"/></g>
${dot ? `<circle cx="392" cy="402" r="86" fill="#000"/><circle cx="392" cy="402" r="62" fill="${dot}"/>` : ''}</svg>`;

const { chromium } = createRequire(join(lib, 'x'))('playwright-core');
const browser = await chromium.launch({ executablePath: chrome });
const page = await browser.newPage();
/** PNG и пиксели одного размера. */
async function raster(size, look) {
  const { png, pixels } = await page.evaluate(async ({ text, size }) => {
    const image = new Image();
    image.src = 'data:image/svg+xml;base64,' + btoa(text);
    await image.decode();
    const canvas = Object.assign(document.createElement('canvas'), { width: size, height: size });
    const context = canvas.getContext('2d');
    context.drawImage(image, 0, 0, size, size);
    return { png: canvas.toDataURL('image/png').split(',')[1], pixels: [...context.getImageData(0, 0, size, size).data] };
  }, { text: svg(size, look), size });
  return { png: Buffer.from(png, 'base64'), pixels };
}
/** Файл .ico: до 128 точек несжатые картинки, которые понимает любой загрузчик Windows, 256 — PNG. */
async function ico(sizes, look) {
  const images = [];
  for (const size of sizes) {
    const { png, pixels } = await raster(size, look);
    if (size >= 256) { images.push([size, png]); continue; }
    const mask = Math.ceil(size / 32) * 4 * size, data = Buffer.alloc(40 + size * size * 4 + mask);
    data.writeUInt32LE(40, 0); data.writeInt32LE(size, 4); data.writeInt32LE(size * 2, 8); data.writeUInt16LE(1, 12); data.writeUInt16LE(32, 14);
    data.writeUInt32LE(size * size * 4 + mask, 20);
    for (let y = 0; y < size; y++) for (let x = 0; x < size; x++) {
      const from = (y * size + x) * 4, to = 40 + ((size - 1 - y) * size + x) * 4;
      data[to] = pixels[from + 2]; data[to + 1] = pixels[from + 1]; data[to + 2] = pixels[from]; data[to + 3] = pixels[from + 3];
    }
    images.push([size, data]);
  }
  const header = Buffer.alloc(6 + 16 * images.length);
  header.writeUInt16LE(1, 2); header.writeUInt16LE(images.length, 4);
  let offset = header.length;
  images.forEach(([size, data], index) => {
    const at = 6 + 16 * index;
    header[at] = header[at + 1] = size % 256;
    header.writeUInt16LE(1, at + 4); header.writeUInt16LE(32, at + 6); header.writeUInt32LE(data.length, at + 8); header.writeUInt32LE(offset, at + 12);
    offset += data.length;
  });
  return Buffer.concat([header, ...images.map(([, data]) => data)]);
}
for (const [folder, size] of [['mdpi', 48], ['hdpi', 72], ['xhdpi', 96], ['xxhdpi', 144], ['xxxhdpi', 192]]) {
  save(`android/app/src/main/res/mipmap-${folder}/ic_launcher.png`, (await raster(size)).png);
}
save('windows/runner/resources/app_icon.ico', await ico([16, 20, 24, 32, 40, 48, 64, 128, 256]));
save('windows/runner/resources/tray_on.ico', await ico([16, 20, 24, 32, 40, 48], { dot: '#34d399' }));
save('windows/runner/resources/tray_off.ico', await ico([16, 20, 24, 32, 40, 48], { grey: true }));
save('docs/icon.png', (await raster(256)).png);
await browser.close();
