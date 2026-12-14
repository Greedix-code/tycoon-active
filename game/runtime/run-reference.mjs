// Run isolated reference assertions without exposing private catalog or selected results.
import {readFileSync} from 'node:fs';
import {kernel,tests} from '../isolated-kernel.mjs';
const p=JSON.parse(readFileSync(new URL('../../gm/system/reward-pool-v1.json',import.meta.url),'utf8'));
console.log(JSON.stringify(tests(kernel(),p)));
