import assert from 'node:assert/strict';
import { request } from 'node:http';
import { test } from 'node:test';
import { createServer } from '../app.js';

function get(port, path, method = 'GET') {
  return new Promise((resolve, reject) => {
    const req = request({ hostname: '127.0.0.1', port, path, method }, (res) => {
      let body = '';
      res.on('data', (chunk) => { body += chunk; });
      res.on('end', () => resolve({ status: res.statusCode, body: JSON.parse(body) }));
    });
    req.on('error', reject);
    req.end();
  });
}

test('health, routing, logging, and HTTP errors', async (t) => {
  const logs = [];
  const server = createServer((message) => logs.push(JSON.parse(message)));
  await new Promise((resolve) => server.listen(0, '127.0.0.1', resolve));
  t.after(() => new Promise((resolve) => server.close(resolve)));
  const port = server.address().port;
  for (const path of ['/health', '/notify/health']) {
    const response = await get(port, path);
    assert.equal(response.status, 200);
    assert.equal(response.body.status, 'ok');
  }
  assert.equal(logs.filter((log) => log.message === 'health request').length, 2);
  for (const path of ['/notify', '/notify/']) {
    assert.equal((await get(port, path)).status, 200);
  }
  assert.equal((await get(port, '/missing')).status, 404);
  assert.equal((await get(port, '//%zz')).status, 404);
  assert.equal((await get(port, '/health?probe=1')).status, 200);
  assert.equal((await get(port, '/health', 'POST')).status, 405);
});
