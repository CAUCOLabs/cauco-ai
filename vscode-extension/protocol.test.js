const assert = require('assert');
const fs = require('fs');
const path = require('path');

const repositoryRoot = path.resolve(__dirname, '..');
const source = fs.readFileSync(path.join(repositoryRoot, 'CAUCO AI', 'CAUCO AI', 'Services', 'VSCodeIntegrationService.swift'), 'utf8');
assert.match(source, /JSONSerialization\.data\(withJSONObject: payload\.merging\(\["token": token\]\)/);
for (const messageType of ['context_request', 'edit_proposal', 'cancel_proposal']) {
  assert.match(source, new RegExp(`type\\": \\"${messageType}\\"`), `${messageType} remains a native protocol message`);
}
assert.match(fs.readFileSync(path.join(__dirname, 'extension.js'), 'utf8'), /request\.token !== token/);
console.log('protocol authentication compatibility regression passed');
