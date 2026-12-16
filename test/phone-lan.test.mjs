import {test} from 'node:test';
import assert from 'node:assert/strict';
import {privateSubnet,phoneRoute} from '../lib/phone-lan.mjs';

test('iPhone LAN listener accepts only a private IPv4 subnet matching its interface', () => {
  for (const host of ['10.1.1.23','192.168.0.5','172.16.1.9','172.31.255.12']) {
    const allowed = privateSubnet(host,'255.255.255.0');
    assert.equal(allowed(host.replace(/\d+$/,'42')),true);
    for (const remote of ['192.0.2.1','127.0.0.1','10.1.2.23','::1','::ffff:10.1.1.23',undefined]) {
      assert.equal(allowed(remote),false);
    }
  }
  for (const host of ['172.15.1.2','172.32.1.1','0.0.0.0','localhost','127.0.0.1','192.0.2.1','fe80::1']) {
    assert.throws(() => privateSubnet(host,'255.255.255.0'));
  }
  for (const mask of ['0.0.0.0','255.255.0.255','255.0.0.0','0xffffff00','255.255.255.255']) {
    assert.throws(() => privateSubnet('192.168.1.7',mask));
  }
});

test('LAN proxy forwards only the explicit device routes with the right verb', () => {
  const uuid = '01234567-89ab-4def-89ab-0123456789ab';
  for (const suffix of ['diagnostics','pairings/pair_'+uuid,'watch/me','watch/feed?limit=20&cursor=123%2B',
    'watch/jobs/job_'+uuid,'watch/jobs/job_'+uuid+'/brief']) {
    const path = '/api/v1/'+suffix;
    assert.equal(phoneRoute('GET',path),path);
    assert.equal(phoneRoute('POST',path),undefined);
  }
  for (const suffix of ['pairings','watch/asks','watch/captures']) {
    const path = '/api/v1/'+suffix;
    assert.equal(phoneRoute('POST',path),path);
    assert.equal(phoneRoute('GET',path),undefined);
  }
  for (const path of ['/owner','/api/state','/api/v1/owner/login','/api/v1/owner/model','/api/v1/watch/../owner/login',
    '/api/v1/watch/feed/../../owner/login','//example.com/api/v1/diagnostics','/api/v1/watch/feed%2F../owner',
    '/api/v1/watch/feed?x=\r\n','/api/v1/watch/me?path=abc','/api/v1/watch/feed?'+ 'a'.repeat(3100)]) {
    for (const verb of ['POST','GET','OPTIONS','DELETE']) assert.equal(phoneRoute(verb,path),undefined);
  }
});
