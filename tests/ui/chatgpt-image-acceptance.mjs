// Someone with only ChatGPT (no Codex, no image API key) can paint a material.
import assert from 'node:assert/strict';
const task = await taskSpace('Margin ChatGPT image');
const page = task.page('p1');
const calls = () => page.evaluate(() => window.__qa.requests.filter(r => /^generate_/.test(r.cmd)));

// Not signed in anywhere: one clear ChatGPT step instead of a dead end.
await page.goto('http://127.0.0.1:1420/tests/ui/app.html?no-codex');
await page.waitForSelector('.art-trigger:not([disabled])');
await page.selectOption('.language-select', 'en');
await page.click('.art-trigger');
await page.waitForSelector('#generation-method');
await page.selectOption('#generation-method', 'image');
await page.waitForSelector('.setup-card');
assert.match(await page.evaluate(() => document.querySelector('.setup-card').textContent), /ChatGPT/);
assert.equal(await page.evaluate(() => document.querySelector('.model-dialog [type=submit]')), null);
console.log('PASS: with neither Codex nor ChatGPT, image generation offers a single ChatGPT sign-in step');

// Signed in to ChatGPT, no Codex: the image route uses the account by itself.
await page.goto('http://127.0.0.1:1420/tests/ui/app.html?no-codex&connected-chatgpt');
await page.waitForSelector('.art-trigger:not([disabled])');
await page.click('.art-trigger');
await page.waitForSelector('#generation-method');
await page.selectOption('#generation-method', 'image');
await page.waitForFunction(() => /ChatGPT/.test(document.querySelector('.connection-summary strong')?.textContent || ''));
assert.equal(await page.evaluate(() => document.querySelectorAll('#generation-setup').length), 0, 'No API key is asked for');
await page.click('.model-dialog form > fieldset > .model-consent input');
await page.click('.model-dialog [type=submit]');
await page.waitForFunction(() => window.__qa.requests.some(r => r.cmd === 'generate_complete_frame'));
const sent = (await calls()).filter(r => r.cmd === 'generate_complete_frame');
assert.equal(sent.length, 1);
assert.equal(sent[0].args.config.image.provider, 'chatgpt');
assert.equal(sent[0].args.config.frameDesign.material, 'auto');
assert.equal(sent[0].args.apiKey, '');
console.log('PASS: a ChatGPT-only user paints a material with the signed-in account, once, without a key');
