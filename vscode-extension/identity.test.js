const assert = require('assert');
const fs = require('fs');
const path = require('path');

const extensionRoot = __dirname;
const manifest = JSON.parse(fs.readFileSync(path.join(extensionRoot, 'package.json'), 'utf8'));
const nativeIntegration = fs.readFileSync(path.join(__dirname, '..', 'CAUCO AI', 'CAUCO AI', 'Services', 'VSCodeIntegrationService.swift'), 'utf8');

assert.strictEqual(manifest.name, 'cauco-ai-connect');
assert.strictEqual(manifest.publisher, 'CAUCOLabs');
assert.strictEqual(`${manifest.publisher}.${manifest.name}`, 'CAUCOLabs.cauco-ai-connect');
assert.strictEqual(manifest.displayName, 'CAUCO AI Connect');
assert.strictEqual(manifest.version, '0.1.0');
assert.strictEqual(manifest.license, 'Apache-2.0');
assert.deepStrictEqual(manifest.repository, { type: 'git', url: 'https://github.com/CAUCOLabs/cauco-ai.git' });
assert.deepStrictEqual(manifest.bugs, { url: 'https://github.com/CAUCOLabs/cauco-ai/issues' });

const pairingAuthority = 'CAUCOLabs.cauco-ai-connect';
assert.match(nativeIntegration, new RegExp(`components\\.host = "${pairingAuthority}"`));
assert.ok(!nativeIntegration.includes('undefined_publisher.cauco-local-context'));

// VS Code documents the URI authority as the exact publisher.name extension ID.
// Keep this assertion explicit so casing changes cannot silently break pairing.
assert.strictEqual(pairingAuthority, `${manifest.publisher}.${manifest.name}`);
console.log('extension identity and pairing URI regressions passed');
