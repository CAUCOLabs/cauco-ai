const vscode = require('vscode');
const net = require('net');
const crypto = require('crypto');

let socket;
let token;
let output;
let proposal;
let pairingEndpoint;
let reconnectTimer;
let reconnectAttempts = 0;
let explicitDisconnect = false;
const maxReconnectAttempts = 3;
const proposalScheme = 'cauco-proposal';

function canonicalPath(value) { return require('fs').realpathSync.native(value); }
function isWithin(root, file) { return file === root || file.startsWith(root.endsWith(require('path').sep) ? root : root + require('path').sep); }
function isActionableDocument(document) {
  return !!document && document.uri && document.uri.scheme === 'file' && document.uri.scheme !== proposalScheme && document.languageId !== 'Log';
}
function authorizedProposal(document, request) {
  if (request.approvalMode !== 'authorized') return false;
  const folder = vscode.workspace.getWorkspaceFolder(document.uri);
  if (!folder || typeof request.workspaceRoot !== 'string' || typeof request.authorizedWorkspaceRoot !== 'string') return false;
  try {
    const workspaceRoot = canonicalPath(folder.uri.fsPath);
    const requestedRoot = canonicalPath(request.workspaceRoot);
    const authorizedRoot = canonicalPath(request.authorizedWorkspaceRoot);
    const filePath = canonicalPath(document.uri.fsPath);
    return workspaceRoot === requestedRoot && authorizedRoot === workspaceRoot && isWithin(authorizedRoot, filePath);
  } catch { return false; }
}

function activate(context) {
  output = vscode.window.createOutputChannel('CAUCO AI Connect');
  output.appendLine('Activated');
  context.subscriptions.push(output);
  context.subscriptions.push(vscode.workspace.registerTextDocumentContentProvider(proposalScheme, { provideTextDocumentContent(uri) { return proposal && uri.toString() === proposal.uri ? proposal.proposedDocument : ''; } }));
  context.subscriptions.push(vscode.workspace.onDidCloseTextDocument(document => {
    if (proposal && document.uri.toString() === proposal.documentURI) {
      sendResult(socket, proposal.id, 'stale', 'Document closed.'); proposal = undefined;
    }
  }));
  const publish = () => {
    const editor = vscode.window.activeTextEditor;
    const document = editor && isActionableDocument(editor.document) ? editor.document : undefined;
    output.appendLine(`Editor event type=active-or-selection document=${document ? require('path').basename(document.uri.fsPath) : '(none)'} selection=${editor && !editor.selection.isEmpty ? 'selection' : 'document'} outcome=callback`);
    sendEditorMetadata();
  };
  context.subscriptions.push(vscode.window.onDidChangeActiveTextEditor(publish));
  context.subscriptions.push(vscode.window.onDidChangeTextEditorSelection(publish));
  context.subscriptions.push(vscode.workspace.onDidChangeTextDocument(publish));
  context.subscriptions.push(vscode.workspace.onDidChangeWorkspaceFolders(publish));
  context.subscriptions.push(vscode.commands.registerCommand('cauco.connect', connect));
  context.subscriptions.push(vscode.commands.registerCommand('cauco.disconnect', disconnect));
  context.subscriptions.push(vscode.window.registerUriHandler({ handleUri(uri) {
    if (uri.path !== '/connect') return;
    const query = new URLSearchParams(uri.query);
    connect(query.get('endpoint'), query.get('token'));
  }}));
}

async function connect(endpoint, suppliedToken) {
  if (socket) closeSocket(false);
  endpoint = endpoint || await vscode.window.showInputBox({ prompt: 'CAUCO pairing address (127.0.0.1:PORT)', placeHolder: '127.0.0.1:12345' });
  if (!endpoint) return;
  suppliedToken = suppliedToken || await vscode.window.showInputBox({ prompt: 'CAUCO session token', password: true, ignoreFocusOut: true });
  if (!suppliedToken) return;
  const match = /^(127\.0\.0\.1):(\d+)$/.exec(endpoint.trim());
  if (!match || Number(match[2]) < 1 || Number(match[2]) > 65535) { vscode.window.showErrorMessage('CAUCO requires an IPv4 loopback address and valid port.'); return; }
  token = suppliedToken;
  pairingEndpoint = { host: match[1], port: Number(match[2]) };
  explicitDisconnect = false;
  reconnectAttempts = 0;
  output.appendLine(`Connecting to ${match[1]}:${match[2]}`);
  const currentSocket = net.createConnection(pairingEndpoint);
  socket = currentSocket;
  currentSocket.setEncoding('utf8');
  let buffer = '';
  currentSocket.on('data', data => {
    buffer += data;
    if (buffer.length > 1_000_000) { disconnect(); return; }
    let newline;
    while ((newline = buffer.indexOf('\n')) >= 0) {
      const line = buffer.slice(0, newline); buffer = buffer.slice(newline + 1);
      let request; try { request = JSON.parse(line); } catch { disconnect(); return; }
      if (request.token !== token) { output.appendLine('Authentication failed'); closeSocket(true); return; }
      if (request.type === 'context_request') {
        const requestId = request.requestId ?? request.requestID;
        output.appendLine(`Context request received requestId=${requestId || '(none)'}`);
        try { sendContext(currentSocket, requestId, request); }
        catch (error) {
          const message = error instanceof Error ? error.message : String(error);
          output.appendLine(`Context exception requestId=${requestId || '(none)'}: ${message}`);
          sendContextError(currentSocket, requestId, 'Unable to retrieve the requested VS Code context.');
        }
      }
      else if (request.type === 'edit_proposal') {
        receiveProposal(currentSocket, request).catch(error => failProposal(currentSocket, request, error));
      }
      else if (request.type === 'cancel_proposal' && proposal && request.requestId === proposal.id) proposal = undefined;
      else output.appendLine(`Ignored request: ${request.type || 'unknown'}`);
    }
  });
  currentSocket.on('error', error => {
    output.appendLine(`Connection error: ${error.code || error.message}`);
    if (socket === currentSocket) handleUnexpectedLoss(currentSocket);
  });
  currentSocket.on('close', () => {
    if (socket !== currentSocket) return;
    proposal = undefined;
    socket = undefined;
    vscode.window.setStatusBarMessage('CAUCO AI disconnected', 3000);
    output.appendLine('Disconnected');
    if (!explicitDisconnect && token && pairingEndpoint) scheduleReconnect();
  });
  currentSocket.on('connect', () => { vscode.window.setStatusBarMessage('CAUCO AI connected', 3000); output.appendLine('Connected'); sendEditorMetadata(currentSocket); });
}

function sendEditorMetadata(connection = socket) {
  if (!connection || connection !== socket || !token) {
    if (output) output.appendLine('Editor metadata event document=(none) selection=document outcome=not-sent');
    return;
  }
  const editor = vscode.window.activeTextEditor;
  const document = editor && isActionableDocument(editor.document) ? editor.document : undefined;
  const selection = editor ? editor.selection : undefined;
  const workspace = document ? vscode.workspace.getWorkspaceFolder(document.uri) : undefined;
  const metadata = { type: 'editor_metadata', token, context: {
    workspaceName: workspace ? workspace.name : '', workspaceRoot: workspace ? workspace.uri.fsPath : '',
    documentURI: document ? document.uri.toString() : null, documentVersion: document ? document.version : null,
    filePath: document ? document.uri.fsPath : null, language: document ? document.languageId : null,
    selectionStartLine: selection ? selection.start.line : null, selectionStartCharacter: selection ? selection.start.character : null,
    selectionEndLine: selection ? selection.end.line : null, selectionEndCharacter: selection ? selection.end.character : null,
    selection: '', document: ''
  }};
  const basename = document ? require('path').basename(document.uri.fsPath) : '(none)';
  const mode = selection && !selection.isEmpty ? 'selection' : 'document';
  output.appendLine(`Editor metadata document=${basename} selection=${mode} outcome=transmitting`);
  connection.write(JSON.stringify(metadata) + '\n', error => {
    output.appendLine(`Editor metadata document=${basename} selection=${mode} outcome=${error ? 'send-failed' : 'sent'}`);
  });
}

function sendContext(connection, requestId, request = {}) {
  if (!connection || connection !== socket) return;
  if (typeof requestId !== 'string' || requestId.length === 0) {
    output.appendLine('Context request rejected: missing requestId');
    return;
  }
  let editor = vscode.window.activeTextEditor;
  let document = editor && isActionableDocument(editor.document) ? editor.document : undefined;
  if (!document) editor = undefined;
  let selection = editor ? document.getText(editor.selection) : '';
  if (request.targetURI) {
    const coordinates = ['startLine', 'startCharacter', 'endLine', 'endCharacter'].map(key => Number(request[key]));
    if (coordinates.some(value => !Number.isInteger(value) || value < 0) || !Number.isInteger(Number(request.targetVersion)) || typeof request.originalHash !== 'string') return sendContextError(connection, requestId, 'The targeted VS Code request is malformed.');
    document = vscode.workspace.textDocuments.find(item => item.uri.toString() === request.targetURI);
    if (!document) return sendContextError(connection, requestId, 'The attached VS Code document is closed.');
    if (!isActionableDocument(document)) return sendContextError(connection, requestId, 'The targeted VS Code document is not editable.');
    const targetRange = new vscode.Range(coordinates[0], coordinates[1], coordinates[2], coordinates[3]);
    if (!document.validatePosition(targetRange.start).isEqual(targetRange.start) || !document.validatePosition(targetRange.end).isEqual(targetRange.end) || targetRange.isEmpty) return sendContextError(connection, requestId, 'The attached VS Code range is invalid.');
    if (document.version !== Number(request.targetVersion)) return sendContextError(connection, requestId, 'The attached VS Code document changed. Attach the selection again.');
    selection = document.getText(targetRange);
    if (crypto.createHash('sha256').update(selection, 'utf8').digest('hex') !== request.originalHash) return sendContextError(connection, requestId, 'The attached VS Code selection changed. Attach it again.');
    editor = undefined;
  }
  const workspace = document ? vscode.workspace.getWorkspaceFolder(document.uri) : undefined;
  const range = editor ? editor.selection : undefined;
  const payload = { type: 'context', token, requestId, context: {
    workspaceName: workspace ? workspace.name : '', workspaceRoot: workspace ? workspace.uri.fsPath : '', documentURI: document ? document.uri.toString() : null, documentVersion: document ? document.version : null,
    selectionStartLine: range ? range.start.line : request.targetURI ? Number(request.startLine) : null, selectionStartCharacter: range ? range.start.character : request.targetURI ? Number(request.startCharacter) : null, selectionEndLine: range ? range.end.line : request.targetURI ? Number(request.endLine) : null, selectionEndCharacter: range ? range.end.character : request.targetURI ? Number(request.endCharacter) : null,
    filePath: document ? document.uri.fsPath : null, language: document ? document.languageId : null,
    selection, document: document ? document.getText() : ''
  }};
  const encoded = JSON.stringify(payload);
  if (Buffer.byteLength(encoded, 'utf8') > 1_000_000) { output.appendLine('Context rejected: payload exceeds 1 MB'); return; }
  output.appendLine(`Context sent requestId=${requestId || '(none)'}`);
  connection.write(encoded + '\n', error => {
    if (error) output.appendLine(`Context write error=${error.message}`);
    else output.appendLine(`Context write completed requestId=${requestId || '(none)'}`);
  });
}

function sendContextError(connection, requestId, error) {
  output.appendLine(`Context rejected requestId=${requestId}: ${error}`);
  connection.write(JSON.stringify({ type: 'context', token, requestId, status: 'error', error }) + '\n');
}

async function receiveProposal(connection, request) {
  const requestId = request.requestId;
  output.appendLine(`Proposal received requestId=${requestId}`);
  if (proposal) return sendResult(connection, request.requestId, 'rejected', 'Another edit proposal is already pending.');
  const document = vscode.workspace.textDocuments.find(item => item.uri.toString() === request.documentURI);
  const uri = document && document.uri.toString();
  const valid = document && request.documentURI === uri && document.version === Number(request.documentVersion) && isActionableDocument(document);
  if (!valid) { output.appendLine(`Proposal validation failed requestId=${requestId}`); return sendResult(connection, request.requestId, 'stale', 'Document changed or unsupported.'); }
  if (request.approvalMode === 'readOnly') return sendResult(connection, request.requestId, 'rejected', 'VS Code editing is disabled.');
  const authorized = authorizedProposal(document, request);
  if (request.approvalMode === 'authorized' && !authorized) return sendResult(connection, request.requestId, 'rejected', 'The file is outside the authorized VS Code workspace.');
  const range = new vscode.Range(Number(request.startLine), Number(request.startCharacter), Number(request.endLine), Number(request.endCharacter));
  if (!document.validatePosition(range.start).isEqual(range.start) || !document.validatePosition(range.end).isEqual(range.end) || range.isEmpty) { output.appendLine(`Proposal validation failed requestId=${requestId}`); return sendResult(connection, request.requestId, 'rejected', 'Invalid or empty selection.'); }
  const original = document.getText(range);
  if (crypto.createHash('sha256').update(original, 'utf8').digest('hex') !== request.originalHash) { output.appendLine(`Proposal selection hash failed requestId=${requestId}`); return sendResult(connection, request.requestId, 'stale', 'Selected text changed.'); }
  const proposedDocument = document.getText().slice(0, document.offsetAt(range.start)) + request.replacementText + document.getText().slice(document.offsetAt(range.end));
  const proposalURI = `${proposalScheme}:/${encodeURIComponent(request.requestId)}?document=${encodeURIComponent(uri)}`;
  proposal = { id: request.requestId, uri: proposalURI, documentURI: uri, documentVersion: Number(request.documentVersion), range, originalHash: request.originalHash, replacementText: request.replacementText, proposedDocument, connection, consumed: false };
  const pending = proposal;
  if (!authorized) {
    output.appendLine(`Proposal opening diff requestId=${requestId}`);
    await vscode.commands.executeCommand('vscode.diff', document.uri, vscode.Uri.parse(proposalURI), 'CAUCO AI Proposed Edit');
  }
  if (proposal !== pending || pending.connection !== connection || connection !== socket) return;
  const choice = authorized ? 'Accept' : await vscode.window.showInformationMessage('CAUCO AI proposed an edit.', 'Accept', 'Reject');
  output.appendLine(`Proposal user decision requestId=${requestId} decision=${choice || 'dismissed'}`);
  if (proposal !== pending || pending.connection !== connection || connection !== socket) return;
  if (choice !== 'Accept') { if (proposal === pending) proposal = undefined; sendResult(connection, request.requestId, 'rejected', 'Rejected by user.'); return; }
  const current = vscode.workspace.textDocuments.find(item => item.uri.toString() === pending.documentURI);
  if (!current || current.uri.scheme !== 'file' || current.version !== pending.documentVersion || !current.validatePosition(pending.range.start).isEqual(pending.range.start) || !current.validatePosition(pending.range.end).isEqual(pending.range.end) || crypto.createHash('sha256').update(current.getText(pending.range), 'utf8').digest('hex') !== pending.originalHash) { if (proposal === pending) proposal = undefined; return sendResult(connection, request.requestId, 'stale', 'Document changed before acceptance.'); }
  if (authorized && !authorizedProposal(current, request)) { if (proposal === pending) proposal = undefined; return sendResult(connection, request.requestId, 'rejected', 'Workspace authorization changed before application.'); }
  if (proposal !== pending || pending.consumed || pending.connection !== connection || connection !== socket) return;
  pending.consumed = true;
  const edit = new vscode.WorkspaceEdit(); edit.replace(current.uri, pending.range, pending.replacementText);
  output.appendLine(`Proposal applying edit requestId=${requestId}`);
  const applied = await vscode.workspace.applyEdit(edit);
  if (proposal === pending) proposal = undefined;
  output.appendLine(`Proposal terminal requestId=${requestId} status=${applied ? 'accepted' : 'failed'}`);
  sendResult(connection, request.requestId, applied ? 'accepted' : 'failed', applied ? '' : 'VS Code rejected the edit.');
}

function failProposal(connection, request, error) {
  const requestId = request.requestId;
  const message = error instanceof Error ? error.message : String(error);
  output.appendLine(`Proposal exception requestId=${requestId}: ${message}`);
  if (proposal && proposal.id === requestId) proposal = undefined;
  sendResult(connection, requestId, 'failed', 'Unable to complete the proposed edit.');
}

function sendResult(connection, requestId, status, message) {
  output.appendLine(`Proposal result requestId=${requestId} status=${status}`);
  connection.write(JSON.stringify({ type: 'edit_result', token, requestId, status, message }) + '\n');
}

function scheduleReconnect() {
  if (reconnectTimer || reconnectAttempts >= maxReconnectAttempts || explicitDisconnect || !token || !pairingEndpoint) return;
  const delay = 500 * (2 ** reconnectAttempts++);
  reconnectTimer = setTimeout(() => {
    reconnectTimer = undefined;
    if (!explicitDisconnect && token && pairingEndpoint) connect(`${pairingEndpoint.host}:${pairingEndpoint.port}`, token);
  }, delay);
}
function handleUnexpectedLoss(connection) {
  if (socket !== connection) return;
  closeSocket(false);
  scheduleReconnect();
}
function closeSocket(invalidateCredentials) {
  proposal = undefined;
  if (reconnectTimer) { clearTimeout(reconnectTimer); reconnectTimer = undefined; }
  if (socket) { const current = socket; socket = undefined; current.destroy(); }
  if (invalidateCredentials) { token = undefined; pairingEndpoint = undefined; explicitDisconnect = true; reconnectAttempts = 0; }
}
function disconnect() { explicitDisconnect = true; closeSocket(true); }
function deactivate() { disconnect(); }
module.exports = { activate, deactivate, __test: { receiveProposal, sendContext, sendEditorMetadata, setSocket(connection) { socket = connection; }, setToken(value) { token = value; }, setOutput(channel) { output = channel; }, cancelProposal(id) { if (proposal && proposal.id === id) proposal = undefined; } } };
