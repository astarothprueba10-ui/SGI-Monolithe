const {test}=require('node:test');const assert=require('node:assert/strict');const fs=require('node:fs');const path=require('node:path');
const read=p=>fs.readFileSync(path.resolve(__dirname,'../../..',p),'utf8');
const sql=read('database/migrations/211_historial_financiero_unificado_v1.sql');
const avisos=read('database/migrations/212_avisos_comerciales_anulacion_v1.sql');
test('consulta financiera no duplica ingresos ni modifica datos',()=>{
 assert.match(sql,/direccion='INGRESO'/);assert.match(sql,/direccion='EGRESO'/);
 assert.match(sql,/s.confirmado-s.egresos/);assert.match(sql,/finance.view/);
 assert.match(sql,/fecha_cierre IS NOT NULL/);
 assert.doesNotMatch(sql,/\b(?:INSERT INTO|UPDATE|DELETE FROM) public\./i);
 assert.match(sql,/REVOKE ALL ON FUNCTION/);
});
test('notificaciones de lote no incluyen cliente y las privadas exigen asignación',()=>{
 assert.match(avisos,/el.codigo='DISPONIBLE'/);assert.match(avisos,/lots.view/);
 assert.match(avisos,/va.es_principal/);assert.match(avisos,/ap.id_asesor=a.id_asesor/);
 assert.match(avisos,/fn_crm_puede_consultar_prospecto/);assert.match(avisos,/sales.view/);
});
test('secciones y código TypeScript transpilan',()=>{
 const ts=require('typescript');
 for(const p of ['pages/Finance.tsx','services/crmBackend.ts','hooks/useFinanceAlertsBell.ts']){
  const s=read('apps/backoffice/src/'+p);
  const r=ts.transpileModule(s,{fileName:p,reportDiagnostics:true,compilerOptions:{jsx:ts.JsxEmit.ReactJSX,target:ts.ScriptTarget.ES2020,module:ts.ModuleKind.ESNext}});
  assert.equal((r.diagnostics??[]).filter(d=>d.category===ts.DiagnosticCategory.Error).length,0,p);
 }
 const s=read('apps/backoffice/src/pages/Finance.tsx');
 for(const name of ['Historial financiero','Ingresos','Egresos','Flujo neto','Distribución por concepto'])assert.ok(s.includes(name),name);
});
