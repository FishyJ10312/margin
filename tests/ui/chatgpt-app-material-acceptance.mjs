// When a ChatGPT plan can't paint through Margin, the person makes the
// material in the ChatGPT app and imports it; Margin itself sends nothing.
import assert from 'node:assert/strict';
const task = await taskSpace('Margin ChatGPT app material');
const page = task.page('p1');

await page.goto('http://127.0.0.1:1420/tests/ui/app.html?no-codex&connected-chatgpt');
await page.waitForSelector('.art-trigger:not([disabled])');
await page.selectOption('.language-select', 'en');
await page.evaluate(() => { window.__qa.copied = ''; Object.defineProperty(navigator, 'clipboard', { configurable: true, value: { writeText: async text => { window.__qa.copied = text; } } }); });
await page.click('.art-trigger');
await page.waitForSelector('#generation-method');
assert.equal(await page.evaluate(() => document.querySelector('.app-route')), null, 'Local art styles do not show the app route');
await page.selectOption('#generation-method', 'image');
await page.waitForSelector('.app-route');
assert.match(await page.evaluate(() => document.querySelector('.app-route h3').textContent), /ChatGPT app/);

await page.click('.app-route li:nth-child(1) button');
await page.waitForFunction(() => window.__qa.copied.includes('SQUARE'));
assert.match(await page.evaluate(() => document.querySelector('.app-route li:nth-child(1) button').textContent), /Copied/);
const promptCall = await page.evaluate(() => window.__qa.requests.find(r => r.cmd === 'app_material_prompt'));
assert.equal(promptCall.args.config.frameDesign.material, 'auto');
console.log('PASS: the prompt, coloured from the photo, is copied for the ChatGPT app');

await page.click('.app-route li:nth-child(3) button');
await page.waitForFunction(() => window.__qa.requests.some(r => r.cmd === 'import_material'));
const imported = await page.evaluate(() => window.__qa.requests.find(r => r.cmd === 'import_material'));
assert.equal(imported.args.path, '/mock/chatgpt-material.png');
await page.waitForSelector('.art-suggestions.complete-result img');
const applied = await page.evaluate(() => window.__qa.requests.filter(r => r.cmd === 'get_preview').at(-1).args.settings.artwork.frameImage);
assert.equal(applied.imagePath, '/mock/chatgpt-app-material.png');
assert.equal(applied.material, true);
const sent = await page.evaluate(() => window.__qa.requests.filter(r => /^generate_/.test(r.cmd)).length);
assert.equal(sent, 0, 'Margin sends no model request on this route');
console.log('PASS: the imported image previews as a material, with no model request from Margin');
