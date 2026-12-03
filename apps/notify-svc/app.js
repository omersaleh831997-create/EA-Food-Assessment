import http from 'node:http';

export function createServer(log = console.log) {
  return http.createServer((req, res) => {
    const path = req.url.split('?')[0];
    res.setHeader('Content-Type', 'application/json');
    if (req.method !== 'GET') {
      res.writeHead(405, { Allow: 'GET' });
      res.end(JSON.stringify({ error: 'method not allowed' }));
      return;
    }
    if (path === '/health' || path === '/notify/health') {
      log(JSON.stringify({ level: 'info', message: 'health request', path }));
      res.end(JSON.stringify({ status: 'ok', service: 'notify-svc' }));
    } else if (path === '/notify' || path === '/notify/') {
      log(JSON.stringify({ level: 'info', message: 'notification request', path }));
      res.end(JSON.stringify({ status: 'ok', message: 'Notification service reached' }));
    } else {
      res.writeHead(404);
      res.end(JSON.stringify({ error: 'not found' }));
    }
  });
}
