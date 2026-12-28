const vscode = require('vscode');
const net = require('net');

let socket;
let token;
let output;

function activate(context) {
  output = vscode.window.createOutputChannel('CAUCO AI Local Context');
  output.appendLine('Activated');
  context.subscriptions.push(output);
  context.subscriptions.push(vscode.commands.registerCommand('cauco.connect', connect));
  context.subscriptions.push(vscode.commands.registerCommand('cauco.disconnect', disconnect));
  context.subscriptions.push(vscode.window.registerUriHandler({ handleUri(uri) {
    if (uri.path !== '/connect') return;
    const query = new URLSearchParams(uri.query);
    connect(query.get('endpoint'), query.get('token'));
  }}));
}

async function connect(endpoint, suppliedToken) {
  if (socket) disconnect();
  endpoint = endpoint || await vscode.window.showInputBox({ prompt: 'CAUCO pairing address (127.0.0.1:PORT)', placeHolder: '127.0.0.1:12345' });
  if (!endpoint) return;
  suppliedToken = suppliedToken || await vscode.window.showInputBox({ prompt: 'CAUCO session token', password: true, ignoreFocusOut: true });
  if (!suppliedToken) return;
  const match = /^(127\.0\.0\.1):(\d+)$/.exec(endpoint.trim());
  if (!match || Number(match[2]) < 1 || Number(match[2]) > 65535) { vscode.window.showErrorMessage('CAUCO requires an IPv4 loopback address and valid port.'); return; }
  token = suppliedToken;
  output.appendLine(`Connecting to ${match[1]}:${match[2]}`);
  const currentSocket = net.createConnection({ host: match[1], port: Number(match[2]) });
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
      if (request.type === 'context_request') {
        const requestId = request.requestId ?? request.requestID;
        output.appendLine(`Context request received requestId=${requestId || '(none)'}`);
        sendContext(currentSocket, requestId);
      }
      else output.appendLine(`Ignored request: ${request.type || 'unknown'}`);
    }
  });
  currentSocket.on('error', error => {
    output.appendLine(`Connection error: ${error.code || error.message}`);
    if (socket === currentSocket) disconnect();
  });
  currentSocket.on('close', () => {
    if (socket !== currentSocket) return;
    socket = undefined;
    vscode.window.setStatusBarMessage('CAUCO AI disconnected', 3000);
    output.appendLine('Disconnected');
  });
  currentSocket.on('connect', () => { vscode.window.setStatusBarMessage('CAUCO AI connected', 3000); output.appendLine('Connected'); });
}

function sendContext(connection, requestId) {
  if (!connection || connection !== socket) return;
  if (typeof requestId !== 'string' || requestId.length === 0) {
    output.appendLine('Context request rejected: missing requestId');
    return;
  }
  const editor = vscode.window.activeTextEditor;
  const document = editor && editor.document;
  const workspace = document ? vscode.workspace.getWorkspaceFolder(document.uri) : undefined;
  const selection = editor ? document.getText(editor.selection) : '';
  const payload = { type: 'context', token, requestId, context: {
    workspaceName: workspace ? workspace.name : '', workspaceRoot: workspace ? workspace.uri.fsPath : '',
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

function disconnect() { if (socket) { socket.destroy(); socket = undefined; } token = undefined; }
function deactivate() { disconnect(); }
module.exports = { activate, deactivate };
