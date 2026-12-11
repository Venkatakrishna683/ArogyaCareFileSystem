import assert from 'node:assert/strict';
import { once } from 'node:events';
import { createServer, request } from 'node:http';
import test from 'node:test';
import { streamedUpload } from './prescription-targeted-hosted.mjs';

test('targeted gateway probe sends exactly 5 MiB + 1 with chunked framing and no Content-Length', async () => {
  let observed;
  const server = createServer(async (incoming, response) => {
    let bytes = 0;
    for await (const chunk of incoming) bytes += chunk.length;
    observed = {
      bytes,
      length: incoming.headers['content-length'],
      encoding: incoming.headers['transfer-encoding'],
      method: incoming.method,
    };
    response.writeHead(413).end();
  });
  try {
    server.listen(0, '127.0.0.1');
    await once(server, 'listening');
    const url = 'http://127.0.0.1:' + server.address().port + '/image';
    const makeRequest = (target, options, callback) => {
      // The loopback fixture has no credentials.
      delete options.headers.apikey;
      return request(target, options, callback);
    };
    assert.equal(await streamedUpload(url, undefined, makeRequest), 413);
    assert.deepEqual(observed, {
      bytes: 5242881, length: undefined, encoding: 'chunked', method: 'PUT',
    });
  } finally {
    server.close();
  }
});
