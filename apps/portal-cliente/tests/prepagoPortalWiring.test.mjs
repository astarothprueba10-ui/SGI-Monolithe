import test from 'node:test';
import assert from 'node:assert/strict';
import {readFileSync} from 'node:fs';
const read=f=>readFileSync(new URL(f,import.meta.url),'utf8');
test('prepago usa Core autenticado, sin rutas de escritura monetaria',()=>{
 const api=read('../src/lib/portalPrepago.ts');
 assert.match(api,/portalCorePost<ProyeccionPrepago>\(base\+'\/proyectar-fecha'/);
 assert.match(api,/portalCorePost<AtencionPrepago>\(base\+'\/atenciones'/);
 assert.doesNotMatch(api,/cotizar|conformar|aplicar|voucher|supabase/i);
});
test('solicitudes reintentan con UUID conservado y separan atencion de pago',()=>{
 const s=read('../src/components/portal/SeguimientoPrepago.tsx');
 assert.match(s,/if\(enCurso.current/);
 assert.match(s,/if\(!pendiente.current\)pendiente.current=\{idSolicitud:crypto.randomUUID\(\)/);
 assert.match(s,/portalPrepago.solicitar\(pendiente.current\)/);
 assert.match(s,/No son pagos/);
});
test('cronograma distingue sustitucion y aplicaciones extraordinarias',()=>{
 const s=read('../src/pages/portal/Cronograma.tsx');
 assert.match(s,/SUSTITUIDA:/);assert.match(s,/AMORTIZACION_CAPITAL/);assert.match(s,/INTERES_DEVENGADO/);
 assert.match(s,/<AmortizacionPortalPanel key=\{actual.idVenta/);
 assert.match(s,/<HistorialVersionesPortal r=\{plan.prepago\}/);
});
test('comparacion se invalida si cambia el plan o capital',()=>{
 const s=read('../src/utils/prepago.ts');
 assert.match(s,/p.idPlanPago!==r.idPlan/);assert.match(s,/capital!==cents\(r.capitalAntes\)/);
 assert.match(s,/r.vinculante!==false/);
});

test('flujo monetario usa rutas específicas y no habilita depósitos desde la estimación',()=>{
 const api=read('../src/lib/portalFlujoPrepago.ts');
 for(const ruta of ['cotizar','conformar','preparar','registrar'])assert.match(api,new RegExp("base\\+'/+"+ruta));
 const ui=read('../src/components/portal/FlujoAmortizacionPortal.tsx');
 assert.match(ui,/datos\?\.habilitado/);assert.match(ui,/cuotasComparables/);
 const archivo=read('../src/components/portal/ComprobanteAmortizacion.tsx');
 assert.match(archivo,/vouchers-ventas-private/);assert.match(archivo,/portalFlujoPrepago\.registrar/);
 assert.doesNotMatch(archivo,/vouchers\/registrar\?destino/);
});
