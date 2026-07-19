// Service C - health-reporting Express microservice
const express = require('express');
const app = express();
const PORT = process.env.PORT || 3000;
const VERSION = process.env.APP_VERSION || '1.0.0';

app.get('/', (req, res) => {
  res.json({ service: 'c', status: 'healthy', version: VERSION });
});

app.get('/healthz', (req, res) => res.status(200).json({ status: 'ok' }));
app.get('/readyz', (req, res) => res.status(200).json({ status: 'ready' }));

if (require.main === module) {
  app.listen(PORT, () => console.log(`service-c listening on ${PORT}`));
}

module.exports = app;
