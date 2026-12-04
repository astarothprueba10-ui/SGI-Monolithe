const {test}=require('node:test');const assert=require('node:assert/strict');const fs=require('node:fs');const path=require('node:path');
const read=p=>fs.readFileSync(path.resolve(__dirname,'../../..',p),'utf8');
const sql=read('database/migrations/213_finanzas_periodo_global_v1.sql');
const ui=read('apps/backoffice/src/pages/Finance.tsx');
test('período global separado de filtros de tabla y sin mezclar monedas',()=>{
 assert.match(ui,/useState<PeriodoCrmModo>\('MES'\)/);
 assert.match(ui,/calcularRangoCrm\(/);assert.match(ui,/periodo:true/);
 assert.match(ui,/moneda:'TODAS',pagina/);assert.doesNotMatch(ui,/aria-label="Moneda"/);
 assert.match(sql,/p_periodo AND b.estado='CONFIRMADO'/);
 assert.match(sql,/WHEN f.moneda='TODAS' THEN NULL/);
 assert.match(sql,/p_periodo AND \(p_moneda='TODAS'/);
 assert.match(sql,/generate_series\(paso.inicio,p_hasta::timestamp,paso.intervalo\)/);
});
test('orden global en SQL antes de paginar y renderizar',()=>{
 assert.match(sql,/ORDER BY "fechaOrdenDia" DESC NULLS LAST,"fechaOrdenHora" DESC NULLS LAST,"claveFila" DESC\s+LIMIT/);
 assert.match(sql,/ORDER BY p\."fechaOrdenDia" DESC NULLS LAST,p\."fechaOrdenHora" DESC NULLS LAST/);
 assert.doesNotMatch(sql,/\b(?:INSERT INTO|UPDATE|DELETE FROM) public\./i);
});
test('KPI en tres columnas y navegación con tarjetas',()=>{
 assert.match(ui,/lg:grid-cols-3/);assert.match(ui,/opcionesIngresos.map/);assert.match(ui,/Evolución de ingresos/);
 const ts=require('typescript');for(const p of ['pages/Finance.tsx','services/crmBackend.ts']){
 const s=read('apps/backoffice/src/'+p);
 const r=ts.transpileModule(s,{fileName:p,reportDiagnostics:true,compilerOptions:{jsx:ts.JsxEmit.ReactJSX,target:ts.ScriptTarget.ES2020,module:ts.ModuleKind.ESNext}});
 assert.equal((r.diagnostics??[]).filter(d=>d.category===ts.DiagnosticCategory.Error).length,0,p);
 }
});
