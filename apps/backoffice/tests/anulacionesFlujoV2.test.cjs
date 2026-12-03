const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const read=p=>fs.readFileSync(path.resolve(__dirname,'../../..',p),'utf8');
const db='database/migrations/';
const front='apps/backoffice/src/';
test('mora usa secuencias de cuotas, saldo confirmado y fecha Lima, sin anular contratos',()=>{
 const s=read(db+'199_anulaciones_mora_y_resumen_v1.sql');
 assert.match(s,/numero_cuota-row_number\(\) OVER\(PARTITION BY a.id_plan_pago ORDER BY a.numero_cuota\)/);
 assert.match(s,/a.saldo_cuota>0 AND a.fecha_vencimiento<p_corte/);
 assert.match(s,/HAVING count\(\*\)>=3/);
 assert.match(s,/MORA_TRES_CUOTAS_DETECTADA/);
 assert.match(s,/ON CONFLICT DO NOTHING/);
 assert.match(s,/cron.schedule\('sgi-mora-tres-cuotas'/);
 const detector=s.slice(s.indexOf('CREATE FUNCTION sgi_finanzas_privado.sp_crm_detectar_mora_tres_cuotas_v1'),s.indexOf('REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_crm_detectar_mora_tres_cuotas_v1'));
 assert.doesNotMatch(detector,/UPDATE public\.(ven_ventas|inm_lotes|pag_pagos|ven_contratos)/);
});
test('ejecución manual exige aprobación, versión vigente y ausencia de impacto financiero',()=>{
 const s=read(db+'200_anulaciones_ejecucion_sin_abonos_v1.sql');
 assert.match(s,/s.estado<>'APROBADA' OR s.version<>p_version/);
 assert.match(s,/p_actor=s.id_usuario_solicitante/);
 assert.match(s,/comprobantesVenta/);
 assert.match(s,/planesHistoricos/);
 assert.match(s,/ANULACION_EJECUTADA/);
 assert.match(s,/FOR UPDATE/);
});
test('liquidación es propuesta independiente, no genera caja y filtra antes de paginar',()=>{
 const s=read(db+'201_anulaciones_propuesta_liquidacion_v1.sql');
 assert.match(s,/CHECK\(recibido=devolucion\+retencion\)/);
 assert.match(s,/ENABLE ROW LEVEL SECURITY/);
 assert.match(s,/importeConciliado/);
 assert.match(s,/movimientoGenerado',false/);
 assert.doesNotMatch(s,/INSERT INTO public\.fin_movimientos/);
 assert.match(s,/p_proyecto/);assert.match(s,/p_desde/);assert.match(s,/p_origen/);
});
test('UI conserva el expediente, filtros, propuesta y ejecución controlada',()=>{
 const s=read(front+'pages/Anulaciones.tsx');
 const a=read(front+'services/anulacionesBackend.ts');
 for(const field of ['accionesDisponibles','EJECUTAR','MORA_TRES_CUOTAS','proponerLiquidacion','setProyecto','setOrigen','setDesde','setHasta','codigoExpediente']) assert.ok(s.includes(field),field);
 assert.match(a,/proponerLiquidacion/);
 const ts=require('typescript');
 for(const p of [front+'pages/Anulaciones.tsx',front+'services/anulacionesBackend.ts']){
  const r=ts.transpileModule(read(p),{fileName:p,reportDiagnostics:true,compilerOptions:{jsx:ts.JsxEmit.ReactJSX,target:ts.ScriptTarget.ES2020,module:ts.ModuleKind.ESNext}});
  assert.equal((r.diagnostics??[]).filter(d=>d.category===ts.DiagnosticCategory.Error).length,0,p);
 }
});
