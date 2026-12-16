import {test} from 'node:test';
import assert from 'node:assert/strict';
import {EventEmitter} from 'node:events';
import {privateSubnet,phoneRoute,followPhoneInterface} from '../lib/phone-lan.mjs';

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
    'watch/jobs/job_'+uuid,'watch/jobs/job_'+uuid+'/brief','watch/jobs/job_'+uuid+'/report']) {
    const path = '/api/v1/'+suffix;
    assert.equal(phoneRoute('GET',path),path);
    assert.equal(phoneRoute('POST',path),undefined);
  }
  for (const suffix of ['pairings','watch/asks','watch/captures','watch/search']) {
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

test('iPhone HTTPS listener follows DHCP, fails closed between polls and never binds all addresses',async()=>{
  let lan = {address:'192.168.0.7',netmask:'255.255.255.0'}, fail = false;
  const servers = [];
  const listener = followPhoneInterface({readInterface:()=>lan,port:4443,create:(_,current) => {
    const server = Object.assign(new EventEmitter(), {
      current,
      listen(port,address) {
        assert.equal(port,4443);
        assert.equal(address,lan.address);
        queueMicrotask(() => fail ? this.emit('error',new Error('busy')) : this.emit('listening'));
      },
      close() { this.closed=true; },
      closeAllConnections() { this.drained=true; }
    });
    servers.push(server);
    return server;
  }});
  await Promise.all([listener.refresh(),listener.refresh()]);
  assert.equal(servers.length,1);
  assert.ok(servers[0].current());
  lan = {...lan,address:'192.168.0.8'};
  assert.ok(!servers[0].current());
  await listener.refresh();
  assert.ok(servers[0].closed && servers[0].drained && servers[1].current());
  lan = {...lan,netmask:'255.255.255.128'};
  await listener.refresh();
  assert.ok(servers[1].closed && servers[2].current());
  lan = undefined;
  await listener.refresh();
  assert.ok(servers[2].closed);
  lan = {address:'203.0.113.50',netmask:'255.255.255.0'};
  await listener.refresh();
  assert.equal(servers.length,3);
  lan = {...lan,address:'10.0.0.8'};
  fail = true;
  await assert.rejects(listener.refresh(),/busy/);
  assert.ok(servers[3].closed);
  fail = false;
  await listener.refresh();
  await listener.close();
  await listener.refresh();
  assert.ok(servers[4].closed && !servers[4].current());
  assert.equal(servers.length,5);
});
