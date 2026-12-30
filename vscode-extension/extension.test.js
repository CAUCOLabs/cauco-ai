const assert = require('assert');
const Module = require('module');

const document = {
  uri: { toString: () => 'file:///tmp/calculator.ts', scheme: 'file', fsPath: '/tmp/calculator.ts' }, version: 7, languageId: 'typescript',
  getText(range) { return range ? (range.isEmpty ? '' : '1 + 1') : 'const value = 1 + 1;\n'; },
  validatePosition(position) { return { isEqual: other => position.line === other.line && position.character === other.character }; },
  offsetAt() { return 0; }
};
const vscode = {
  workspace: { textDocuments: [document], getWorkspaceFolder: () => undefined, applyEdit: async edit => { document.appliedEdit = edit; return true; } },
  commands: { executeCommand: async () => {} },
  window: { activeTextEditor: { document, selection: { start: { line: 0, character: 0 }, end: { line: 0, character: 0 }, isEmpty: true } }, showInformationMessage: async () => 'Reject' },
  Uri: { parse: value => ({ toString: () => value }) },
  Range: function (sl, sc, el, ec) { this.start = { line: sl, character: sc }; this.end = { line: el, character: ec }; this.isEmpty = false; },
  WorkspaceEdit: function () { this.replace = () => {}; }
};
const originalLoad = Module._load;
Module._load = function (request, parent, isMain) { return request === 'vscode' ? vscode : originalLoad(request, parent, isMain); };
const extension = require('./extension');
Module._load = originalLoad;
const connection = { write() {} };
extension.__test.setSocket(connection);
extension.__test.setToken('test-token');
extension.__test.setOutput({ appendLine() {} });
const request = { requestId: 'one', documentURI: document.uri.toString(), documentVersion: '7', startLine: 0, startCharacter: 0, endLine: 0, endCharacter: 5, originalHash: require('crypto').createHash('sha256').update('1 + 1').digest('hex'), replacementText: '2' };

(async () => {
  const contextResults = [];
  connection.write = value => contextResults.push(JSON.parse(value));
  extension.__test.sendContext(connection, 'document-1', { type: 'context_request', requestId: 'document-1' });
  assert.equal(contextResults[0].requestId, 'document-1');
  assert.equal(contextResults[0].context.selection, '');
  assert.equal(contextResults[0].context.document, 'const value = 1 + 1;\n');
  assert.equal(contextResults[0].context.selectionStartLine, 0);
  assert.equal(contextResults[0].context.selectionEndLine, 0);
  extension.__test.sendEditorMetadata(connection);
  assert.equal(contextResults[1].type, 'editor_metadata');
  assert.equal(contextResults[1].context.document, '');
  assert.equal(contextResults[1].context.filePath, '/tmp/calculator.ts');
  const targeted = { type: 'context_request', requestId: 'targeted-1', targetURI: document.uri.toString(), targetVersion: '7', startLine: '0', startCharacter: '0', endLine: '0', endCharacter: '5', originalHash: request.originalHash };
  extension.__test.sendContext(connection, targeted.requestId, targeted);
  assert.equal(contextResults[2].requestId, 'targeted-1');
  assert.equal(contextResults[2].context.selection, '1 + 1');
  extension.__test.sendContext(connection, 'malformed-1', { type: 'context_request', targetURI: document.uri.toString(), startLine: 'NaN' });
  assert.equal(contextResults[3].requestId, 'malformed-1');
  assert.equal(contextResults[3].status, 'error');
  let release;
  vscode.commands.executeCommand = () => new Promise(resolve => { release = resolve; });
  const first = extension.__test.receiveProposal(connection, request);
  await new Promise(resolve => setImmediate(resolve));
  const results = [];
  connection.write = value => results.push(JSON.parse(value));
  await extension.__test.receiveProposal(connection, { ...request, requestId: 'two' });
  assert.equal(results[0].status, 'rejected');
  release();
  vscode.window.showInformationMessage = async () => 'Accept';
  await first;
  assert.ok(document.appliedEdit, 'accepted proposal applies a WorkspaceEdit');
  console.log('extension production-path regressions passed');
})().catch(error => { console.error(error); process.exitCode = 1; });
