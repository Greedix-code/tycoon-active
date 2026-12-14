import {readFileSync} from 'node:fs';
import {kernel} from '../isolated-kernel.mjs';
import {scenarios} from './scenario-tests.mjs';
const load=p=>JSON.parse(readFileSync(new URL(p,import.meta.url),'utf8'));
console.log(JSON.stringify(scenarios(kernel(),load('../../gm/system/reward-pool-v1.json'),load('../../gm/system/effect-adapters-v1.json'))));
