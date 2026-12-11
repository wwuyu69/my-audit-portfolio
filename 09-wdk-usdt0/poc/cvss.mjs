const W = { AV:{N:0.85,A:0.62,L:0.55,P:0.2}, AC:{L:0.77,H:0.44}, PR:{N:0.85,L:0.62,H:0.27}, UI:{N:0.85,R:0.62}, CIA:{H:0.56,L:0.22,N:0} }
const rup = (x) => Math.ceil(x*10 - 1e-9)/10
function cvss(m){
  const iss = 1 - (1-W.CIA[m.C])*(1-W.CIA[m.I])*(1-W.CIA[m.A])
  const imp = 6.42*iss
  const exp = 8.22*W.AV[m.AV]*W.AC[m.AC]*W.PR[m.PR]*W.UI[m.UI]
  const base = imp<=0?0:rup(Math.min(imp+exp,10))
  return { base: base, imp: imp.toFixed(3), exp: exp.toFixed(3) }
}
const cases = {
 'F1 目的地错配 (UI:R, I:H/A:H)': {AV:'N',AC:'L',PR:'N',UI:'R',C:'N',I:'H',A:'H'},
 'F1 无交互变体 (UI:N)': {AV:'N',AC:'L',PR:'N',UI:'N',C:'N',I:'H',A:'H'},
 'F2 原生币索取 (UI:R, I:H/A:H)': {AV:'N',AC:'L',PR:'N',UI:'R',C:'N',I:'H',A:'H'},
 'F3 helper 授权劫持 (UI:R, I:H/A:H)': {AV:'N',AC:'L',PR:'N',UI:'R',C:'N',I:'H',A:'H'},
 'F3 只计本次额度 (I:H/A:N)': {AV:'N',AC:'L',PR:'N',UI:'R',C:'N',I:'H',A:'N'},
 'F4 #42 被 RPC 绕过 (AC:H, A:L)': {AV:'N',AC:'H',PR:'N',UI:'R',C:'N',I:'N',A:'L'},
 'F4 若按 AC:L 计': {AV:'N',AC:'L',PR:'N',UI:'R',C:'N',I:'N',A:'L'},
 'F5 错误语义 (A:L)': {AV:'N',AC:'H',PR:'N',UI:'R',C:'N',I:'N',A:'L'}
}
for (const [k,v] of Object.entries(cases)) { const r = cvss(v); console.log(k.padEnd(38), 'base=' + r.base.toFixed(1), ' impact=' + r.imp, ' exploit=' + r.exp) }
