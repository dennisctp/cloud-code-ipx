// Makes many WASM functions hot (so V8 recompiles them) while hot JS runs: triggers the W^X race.
const leb=n=>{const o=[];do{let b=n&127;n>>>=7;if(n)b|=128;o.push(b)}while(n);return o};
const sec=(id,b)=>[id,...leb(b.length),...b];
const N=60;
function mod(seed){
  const body=[0]; for(let i=0;i<150;i++) body.push(0x20,0,0x41,...leb((seed+i)&63),0x6a,0x21,0); body.push(0x20,0,0x0b);
  const f=[...leb(body.length),...body], code=[...leb(N)], ex=[...leb(N)];
  for(let i=0;i<N;i++){ for(const x of f) code.push(x); const n=[...`f${i}`].map(c=>c.charCodeAt()); ex.push(n.length,...n,0,...leb(i)); }
  return new Uint8Array([0,97,115,109,1,0,0,0,...sec(1,[1,0x60,1,0x7f,1,0x7f]),...sec(3,[...leb(N),...Array(N).fill(0)]),...sec(7,ex),...sec(10,code)]);
}
const hot=k=>{let s=0;for(let i=0;i<2e4;i++)s=(s+i*k)|0;return s};
let mods=0,calls=0; const end=Date.now()+3500;
while(Date.now()<end){
  const e=(await WebAssembly.instantiate(await WebAssembly.compile(mod(mods)))).exports; mods++;
  for(let r=0;r<40;r++){ for(let i=0;i<N;i++){const f=e['f'+i];for(let k=0;k<400;k++){f(k);calls++}} hot(r); }
}
console.log('OK pid',process.pid,'mods',mods,'calls',calls,process.execArgv.slice(3).join(' '));
