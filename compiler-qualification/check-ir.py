#!/usr/bin/env python3
"""Conservative IR qualification: syntax alone, declarations, or non-null sign do not pass."""
from pathlib import Path
import sys,json,re,hashlib
D=Path(sys.argv[1])
def code(name,phase):
 p=D/f'{name}-{phase}.exit';return int(p.read_text()) if p.exists() else None
def function(ir,name):
 m=re.search(r'^define[^\n]*@'+re.escape(name)+r'\([^\n]*\)[^\n]*\{\n(.*?)^\}',ir,re.M|re.S)
 return m[1] if m else ''
def lhs(line):
 m=re.match(r'\s*(%[-a-zA-Z0-9_.$]+)\s*=\s*',line);return m[1] if m else None
def refs(line):
 return set(re.findall(r'%[-a-zA-Z0-9_.$]+',line))
def derived_witness(body,calls,terminator):
 """Conservative SSA witness of direct sign result stored or auth result returned.
 Different lowering is manually reviewable, never silently considered pass."""
 origin={lhs(l) for l in calls};origin.discard(None)
 known=set(origin)
 found=[]
 for l in body.splitlines():
  t=l.strip()
  if t.startswith(terminator) and refs(t)&known:found.append(t)
  a=lhs(t)
  if a and re.search(r'=\s*(?:inttoptr|ptrtoint|bitcast|addrspacecast)\b',t) and refs(t)&known:
   known.add(a)
 return found
def ir_evidence(name,n):
 f=D/f'{name}.ll'
 if not f.exists():return {}
 ir=f.read_text();null=function(ir,f'qual{n}_store_null');store=function(ir,f'qual{n}_store_value');load=function(ir,f'qual{n}_load')
 signs=lambda s:[l.strip() for l in s.splitlines() if re.search(r'\bcall\b.*@llvm\.ptrauth\.sign(?:\.|\()',l)]
 auths=lambda s:[l.strip() for l in s.splitlines() if re.search(r'\bcall\b.*@llvm\.ptrauth\.auth(?:\.|\()',l)]
 blends=lambda s:[l.strip() for l in s.splitlines() if re.search(r'\bcall\b.*@llvm\.ptrauth\.blend(?:\.|\()',l)]
 ns=signs(null);na=auths(load)
 zero=[l for l in ns if re.search(r'@llvm\.ptrauth\.sign[^\(]*\(\s*(?:i64\s+0|ptr\s+null)\s*,',l)]
 # Require a zero-sign call's output actually flows to final field store and auth output to returned value.
 null_stores=[l.strip() for l in null.splitlines() if l.strip().startswith('store ')]
 signed_stores=derived_witness(null,zero,'store ')
 returns=[l.strip() for l in load.splitlines() if l.strip().startswith('ret ')]
 authenticated_returns=derived_witness(load,na,'ret ')
 before_auth=load.split(na[0],1)[0] if na else load
 conditional=[l.strip() for l in before_auth.splitlines() if re.search(r'\bbr\s+i1\b|\bswitch\s+i|^\s*ret\s',l)]
 zero_tests=[l.strip() for l in before_auth.splitlines() if re.search(r'\bicmp\s+(?:ne|eq)\s+(?:ptr|i64)\b.*(?:null|,\s*0\b)',l)]
 sign_blend=any(refs(s)&{lhs(l) for l in blends(null)} for s in zero)
 auth_blend=any(refs(a)&{lhs(l) for l in blends(load)} for a in na)
 evidence={'functions_found':all((null,store,load)),'null_store_sign_calls':ns,'explicit_zero_or_null_sign':zero,
  'null_store_address_blend':blends(null),'null_sign_uses_blend':sign_blend,'null_signed_store_witness':signed_stores,
  'null_final_store_is_signed':bool(null_stores and null_stores[-1] in signed_stores),
  'nonnull_store_sign_calls':signs(store),'load_auth_calls':na,'load_address_blend':blends(load),'load_auth_uses_blend':auth_blend,
  'load_pre_auth_conditional_or_early_return':conditional,'load_pre_auth_zero_tests':zero_tests,
  'authenticated_return_witness':authenticated_returns,'all_returns_auth_derived':bool(returns and all(l in authenticated_returns for l in returns))}
 asm=D/f'{name}.s'
 if asm.exists():
  s=asm.read_text()
  evidence['assembly_sha256']=hashlib.sha256(asm.read_bytes()).hexdigest()
  def asmfunc(fn):
   m=re.search(r'^_?'+re.escape(fn)+r':[^\n]*\n(.*?)(?=^\s*\.cfi_endproc|^\s*\.globl|\Z)',s,re.M|re.S)
   return m[1] if m else ''
  ins=lambda s,op:[l.strip() for l in s.splitlines() if re.search(r'^\s*'+op+r'[abcd][a-z]*\b',l,re.I)]
  evidence['assembly_null_store_pac']=ins(asmfunc(f'qual{n}_store_null'),'pac')
  evidence['assembly_load_aut']=ins(asmfunc(f'qual{n}_load'),'aut')
  evidence['assembly_nonnull_store_pac']=ins(asmfunc(f'qual{n}_store_value'),'pac')
 evidence['ir_sha256']=hashlib.sha256(f.read_bytes()).hexdigest()
 return evidence
control=ir_evidence('control',3);qual=ir_evidence('auth-null',4)
out={'schema_control_syntax_exit':code('control','syntax'),'schema_control_ir_exit':code('control','ir'),'schema_control_asm_exit':code('control','asm'),
 'schema_four_syntax_exit':code('auth-null','syntax'),'schema_four_ir_exit':code('auth-null','ir'),'schema_four_asm_exit':code('auth-null','asm'),
 'control':control,'four_operand':qual,'scope':'compile-only synthetic source to IR/assembly, no actual ARM authentication execution',
 'full_stock_genassym_qualification':False}
baseline=all(out[f'schema_control_{p}_exit']==0 for p in ('syntax','ir','asm')) and control.get('functions_found') and control.get('nonnull_store_sign_calls') and control.get('load_auth_calls') and not control.get('null_store_sign_calls') and control.get('assembly_nonnull_store_pac') and control.get('assembly_load_aut')
four=all(out[f'schema_four_{p}_exit']==0 for p in ('syntax','ir','asm')) and all(qual.get(k) for k in ('functions_found','explicit_zero_or_null_sign','null_sign_uses_blend','null_final_store_is_signed','nonnull_store_sign_calls','load_auth_calls','load_auth_uses_blend','all_returns_auth_derived','assembly_null_store_pac','assembly_load_aut')) and not qual.get('load_pre_auth_conditional_or_early_return') and not qual.get('load_pre_auth_zero_tests')
if not baseline:out['status']='CONTROL_FAILED_REVIEW'
elif out['schema_four_syntax_exit']!=0:out['status']='FOUR_OPERAND_SYNTAX_BLOCKED'
elif four:out['status']='RECOGNIZED_AUTH_NULL_IR_QUALIFIED'
else:out['status']='FOUR_OPERAND_NOT_SEMANTICALLY_QUALIFIED_MANUAL_REVIEW'
(D/'qualification.json').write_text(json.dumps(out,indent=2)+'\n')
print(out['status'])
print(json.dumps(out,indent=2))
raise SystemExit(0 if out['status']=='RECOGNIZED_AUTH_NULL_IR_QUALIFIED' else 2)
