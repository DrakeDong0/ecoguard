import assert from 'node:assert/strict';
import { readFile, writeFile } from 'node:fs/promises';
import { launchChrome } from './browser/chrome.mjs';

// Regenerate the checked-in PNGs after editing the vector source.
// Chrome manifest and toolbar icons require raster images.
const source = await readFile(new URL('../extension/icon.svg', import.meta.url), 'utf8');
const browser = await launchChrome();
try {
  const page = await browser.page('about:blank');
  for (const size of [16, 24, 32, 48, 128]) {
    const data = await page.evaluate(`(async () => {
      const image = new Image();
      image.src = ${JSON.stringify('data:image/svg+xml;base64,' + Buffer.from(source).toString('base64'))};
      await image.decode();
      const canvas = document.createElement('canvas');
      canvas.width = canvas.height = ${size};
      canvas.getContext('2d').drawImage(image, 0, 0, ${size}, ${size});
      return canvas.toDataURL('image/png').split(',')[1];
    })()`);
    const png = Buffer.from(data, 'base64');
    assert.equal(png.readUInt32BE(16), size);
    assert.equal(png.readUInt32BE(20), size);
    await writeFile(new URL(`../extension/icon-${size}.png`, import.meta.url), png);
  }
  console.log('Rendered EcoGuard icons at 16, 24, 32, 48 and 128 pixels.');
} finally {
  await browser.close();
}
