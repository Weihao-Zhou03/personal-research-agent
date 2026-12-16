import {parseArgs} from 'node:util';
import {networkInterfaces} from 'node:os';
import {execFileSync} from 'node:child_process';
import {readFileSync,statSync} from 'node:fs';
import {resolve,join} from 'node:path';
import {once} from 'node:events';
import {X509Certificate} from 'node:crypto';
import {createApp} from '../server.mjs';
import {ThinkFlowClient} from '../lib/thinkflow.mjs';
import {phoneGateway,privateSubnet,followPhoneInterface} from '../lib/phone-lan.mjs';

process.umask(0o077);
const {values} = parseArgs({options:{
  'data-dir':{type:'string'},'tls-dir':{type:'string'},interface:{type:'string',default:'en0'},
  port:{type:'string',default:'4443'},'admin-port':{type:'string',default:'4319'}
}});
if (!values['data-dir'] || !values['tls-dir']) throw new Error('Specify --data-dir and --tls-dir outside the repository');
const dataDir = resolve(values['data-dir']), tls = resolve(values['tls-dir']);
const port = Number(values.port), adminPort = Number(values['admin-port']);
if (![port,adminPort].every(p => Number.isInteger(p) && p >= 1024 && p <= 65535)) throw new Error('Invalid port');
if (!statSync(join(dataDir,'workspace.sqlite')).isFile()) throw new Error('Run init-owner first');
if ([dataDir,tls,join(tls,'server.key')].some(file => statSync(file).mode & 0o077)) throw new Error('Use private directories and a private server key');
const readInterface = () => networkInterfaces()[values.interface]?.find(n => !n.internal && n.family === 'IPv4');
const lan = readInterface();
if (!lan) throw new Error('Connect the Mac to Wi-Fi or specify --interface');
privateSubnet(lan.address,lan.netmask);
const name = execFileSync('scutil',['--get','LocalHostName'],{encoding:'utf8'}).trim().toLowerCase() + '.local';
const authority = `${name}:${port}`;
const cert = readFileSync(join(tls,'server.pem')), key = readFileSync(join(tls,'server.key'));
const leaf = new X509Certificate(cert);
if (leaf.checkHost(name,{subject:'never',wildcards:false}) !== name || Date.parse(leaf.validTo) <= Date.now() ||
    !leaf.verify(new X509Certificate(readFileSync(join(tls,'ca.pem'))).publicKey)) {
  throw new Error('Generate a new local certificate and rebuild the iPhone Debug app');
}
const thinkflowClient = new ThinkFlowClient({
  baseUrl:process.env.PERSONAL_AGENT_THINKFLOW_BASE_URL || 'http://127.0.0.1:18437',
  userId:process.env.PERSONAL_AGENT_THINKFLOW_USER_ID || 'local'
});
const app = await createApp({dataDir, mode:'local', storage:'sqlite', detectProxy:false, thinkflowClient});
const log = event => console.log(JSON.stringify({at:new Date().toISOString(),...event}));
const gateway = followPhoneInterface({readInterface, port, log,
  create:(lan,current) => phoneGateway({...lan, current, authority, backendPort:adminPort, cert, key, log})});
let timer;
async function close() {
  clearInterval(timer);
  await gateway.close();
  await app.close();
}
try {
  app.server.listen(adminPort,'127.0.0.1');
  await once(app.server,'listening');
  await gateway.refresh();
  timer = setInterval(() => gateway.refresh().catch(() => log({event:'listenerError'})), 5000);
  timer.unref();
  console.log(`iPhone https://${authority} · Mac http://127.0.0.1:${adminPort}/owner`);
  for (const signal of ['SIGINT','SIGTERM']) process.once(signal, close);
} catch (error) {
  await close();
  throw error;
}
