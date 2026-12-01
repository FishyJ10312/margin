// Anyone can paint a material after pasting one OpenAI API key, once; the
// model stays selectable and the key never travels with generation requests.
import assert from 'node:assert/strict';
const task = await taskSpace('Margin image key');
const page = task.page('p1');
const requests = cmd => page.evaluate(c => window.__qa.requests.filter(r => r.cmd === c), cmd);

await page.goto('http://127.0.0.1:1420/tests/ui/app.html?no-codex&connected-chatgpt');
await page.waitForSelector('.art-trigger:not([disabled])');
await page.selectOption('.language-select', 'en');
await page.click('.art-trigger');
await page.waitForSelector('#generation-method');
await page.selectOption('#generation-method', 'image');
await page.waitForSelector('#panel-image-key');
assert.equal(await page.evaluate(() => document.querySelector('.model-dialog [type=submit]')), null, 'Nothing can be generated before connecting');
assert.ok(await page.evaluate(() => !!document.querySelector('.app-route')), 'The ChatGPT app fallback is offered while no key is connected');
assert.equal((await requests('connect_image_key')).length, 0);
console.log('PASS: without Codex or a key, image generation asks for one OpenAI key in place');

await page.fill('#panel-image-key', 'not a key');
await page.click('.key-connect .button');
await page.waitForSelector('.key-connect [role=alert]');
await page.fill('#panel-image-key', '  sk-proj-abcdefghijklmnop1234 ');
await page.press('#panel-image-key', 'Enter');
await page.waitForSelector('#panel-image-model');
assert.match(await page.evaluate(() => document.querySelector('.connection-summary').textContent), /OpenAI API[\s\S]*sk-…1234/);
assert.equal(await page.evaluate(() => document.querySelector('#panel-image-key')), null);
assert.equal(await page.evaluate(() => document.querySelector('.app-route')), null, 'The fallback steps aside once connected');
assert.equal(await page.evaluate(() => document.querySelector('#panel-image-model').value), 'gpt-image-2.5-flare');
await page.selectOption('#panel-image-model', 'gpt-image-2.6-sunburst');
await page.click('.model-dialog form > fieldset > .model-consent input');
await page.click('.model-dialog [type=submit]');
await page.waitForFunction(() => window.__qa.requests.some(r => r.cmd === 'generate_complete_frame'));
const sent = await requests('generate_complete_frame');
assert.equal(sent.length, 1);
assert.equal(sent[0].args.config.image.provider, 'openai');
assert.equal(sent[0].args.config.image.baseUrl, 'https://api.openai.com/v1');
assert.equal(sent[0].args.config.image.model, 'gpt-image-2.6-sunburst');
assert.equal(sent[0].args.config.frameDesign.material, 'auto');
assert.equal(sent[0].args.apiKey, '', 'The saved key stays in the backend');
console.log('PASS: one pasted key connects, the model stays selectable, and one material request goes out without the key');

// Next launch: the saved key is simply there.
await page.goto('http://127.0.0.1:1420/tests/ui/app.html?no-codex&saved-key');
await page.waitForSelector('.art-trigger:not([disabled])');
await page.click('.art-trigger');
await page.waitForSelector('#generation-method');
await page.selectOption('#generation-method', 'image');
await page.waitForSelector('#panel-image-model');
assert.equal(await page.evaluate(() => document.querySelector('.setup-card')), null);
assert.match(await page.evaluate(() => document.querySelector('.connection-summary small').textContent), /sk-…WXYZ/);
console.log('PASS: a key connected earlier is used after relaunch without asking again');
