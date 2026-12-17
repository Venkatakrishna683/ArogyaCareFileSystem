import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer } from 'node:http';

// Forward one request, then close the client socket without forwarding any
// response bytes. The callback must verify the upstream commit succeeded.
export async function dropConfirmationResponse(forward) {
  let forwarded;
  const server = createServer((request) => {
    forwarded = Promise.resolve().then(forward);
    forwarded.then(() => request.socket.destroy(), () => request.socket.destroy());
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  try {
    await assert.rejects(
      fetch('http://127.0.0.1:' + server.address().port, {
        method: 'POST', signal: AbortSignal.timeout(15000),
      }),
      (error) => ['UND_ERR_SOCKET', 'ECONNRESET'].includes(error.cause?.code),
    );
    assert(forwarded, 'The proxy did not receive confirmation');
    await forwarded;
  } finally {
    await new Promise((resolve) => server.close(resolve));
  }
}
