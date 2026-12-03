import { createServer } from './app.js';

const server = createServer();
server.listen(Number(process.env.PORT || 3000), '0.0.0.0', () => {
  console.log(JSON.stringify({ level: 'info', message: 'notify-svc started' }));
});
for (const signal of ['SIGTERM', 'SIGINT']) {
  process.once(signal, () => {
    console.log(JSON.stringify({ level: 'info', message: 'shutting down', signal }));
    server.close((error) => process.exit(error ? 1 : 0));
    server.closeIdleConnections();
    setTimeout(() => process.exit(1), 25000).unref();
  });
}
