// A tiny REST API with no libraries, so every line is visible.
// The same file runs 3 times. Only the environment variables differ.
const http = require('node:http');

const NAME = process.env.SERVER_NAME || 'api';
const PORT = Number(process.env.PORT || 3000);
const DELAY_MS = Number(process.env.DELAY_MS || 20); // pretend work, like waiting for a database

let handled = 0;  // requests finished since the last reset
let inFlight = 0; // requests being worked on right now

function sendJson(res, status, body) {
  res.writeHead(status, { 'Content-Type': 'application/json', 'X-Served-By': NAME });
  res.end(JSON.stringify(body) + '\n');
}

const server = http.createServer((req, res) => {
  const route = `${req.method} ${req.url}`;

  if (route === 'GET /api/hello') {
    inFlight++;
    // setTimeout does not block Node, so one server can wait on many requests at once.
    setTimeout(() => {
      inFlight--;
      handled++;
      sendJson(res, 200, { message: 'Hello!', servedBy: NAME, delayMs: DELAY_MS });
    }, DELAY_MS);
    return;
  }
  if (route === 'GET /stats') return sendJson(res, 200, { server: NAME, handled, inFlight });
  if (route === 'POST /stats/reset') {
    handled = 0;
    return sendJson(res, 200, { server: NAME, handled, inFlight });
  }
  sendJson(res, 404, { error: 'Not found' });
});

// Keep idle connections open longer than Nginx does (60s), so Nginx never reuses one we just closed.
server.keepAliveTimeout = 65_000;

server.listen(PORT, () => console.log(`${NAME} listening on ${PORT}, delay ${DELAY_MS}ms`));

// Stop quickly when Docker asks us to.
process.on('SIGTERM', () => process.exit(0));
