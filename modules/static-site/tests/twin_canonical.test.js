// Behaviour test for the twin-canonical function (viewer response): renders the
// template and checks which responses get the Link header. The old twin address
// also runs through the viewer-request function, which answers before this one.
// Run: node modules/static-site/tests/twin_canonical.test.js
'use strict';
const assert = require('assert');
const fs = require('fs');
const path = require('path');

function load(name, values) {
  let code = fs.readFileSync(path.join(__dirname, '..', 'functions', name), 'utf8');
  for (const key of Object.keys(values)) code = code.replace('${jsonencode(' + key + ')}', JSON.stringify(values[key]));
  assert.ok(!code.includes('${'), name + ': every template value is filled in');
  return new Function(code + '\nreturn handler;')();
}

const twin = load('twin-canonical.js.tftpl', { canonical_host: 'example.org' });
const viewerRequest = load('viewer-request.js.tftpl', {
  canonical_host: 'example.org',
  redirect_hosts: ['www.example.org'],
  path_redirects: { '/claims/': '/research/claims/' }
});

function link(uri, status, host) {
  const response = { statusCode: status || 200, headers: { 'content-type': { value: 'text/markdown; charset=utf-8' } } };
  const r = twin({ request: { uri: uri, headers: { host: { value: host || 'example.org' } }, querystring: {} }, response: response });
  assert.strictEqual(r.headers['content-type'].value, 'text/markdown; charset=utf-8', 'other headers stay');
  assert.strictEqual(r.statusCode, status || 200, 'the status stays');
  return r.headers.link ? r.headers.link.value : null;
}

const cases = [
  ['/index.html.md', 200, 'example.org', '<https://example.org/>; rel="canonical"', 'root twin'],
  ['/research/claims/index.html.md', 200, 'example.org', '<https://example.org/research/claims/>; rel="canonical"', 'nested twin'],
  ['/research/claims/index.html.md', 200, 'next.example.org', '<https://example.org/research/claims/>; rel="canonical"', 'test host: canonical host in the header'],
  ['/research/claims/index.html.md', 304, 'example.org', '<https://example.org/research/claims/>; rel="canonical"', 'revalidation'],
  ['/research/claims/index.html.md', 206, 'example.org', '<https://example.org/research/claims/>; rel="canonical"', 'range request'],
  ['/caf%C3%A9/index.html.md', 200, 'example.org', '<https://example.org/caf%C3%A9/>; rel="canonical"', 'percent-encoding stays'],
  ['/', 200, 'example.org', null, 'page'],
  ['/research/claims/index.html', 200, 'example.org', null, 'index document'],
  ['/research/notes.md', 200, 'example.org', null, 'a .md that is not a twin'],
  ['/research/old-index.html.md', 200, 'example.org', null, 'a name that only ends like a twin'],
  ['/llms.txt', 200, 'example.org', null, 'llms.txt'],
  ['/claims/index.html.md', 301, 'example.org', null, 'redirect'],
  ['/nope/index.html.md', 404, 'example.org', null, 'missing twin'],
  ['/a>; rel="x", </index.html.md', 200, 'example.org', null, 'a path that would break out of the header']
];
for (const [uri, status, host, want, name] of cases) assert.strictEqual(link(uri, status, host), want, name);

const old = viewerRequest({ request: { uri: '/claims/index.html.md', headers: { host: { value: 'example.org' } }, querystring: {} } });
assert.strictEqual(old.statusCode, 301, 'an old twin address still redirects');
assert.strictEqual(old.headers.location.value, 'https://example.org/research/claims/index.html.md', 'to the twin at its new address');

const current = viewerRequest({ request: { uri: '/research/claims/index.html.md', headers: { host: { value: 'example.org' } }, querystring: {} } });
assert.strictEqual(current.uri, '/research/claims/index.html.md', 'the viewer-request function leaves a current twin address alone');

console.log('twin_canonical: ' + (cases.length + 2) + ' cases pass');
