const {test}=require('node:test');
const assert=require('node:assert/strict');
const {readFileSync}=require('node:fs');
const {resolve}=require('node:path');
const read=p=>readFileSync(resolve(__dirname,'../../..',p),'utf8');
const front='apps/backoffice/src/components/finance/';
test('finanzas revisa iniciales sin permitir su registro independiente',()=>{
 const ventas=read(front+'VentasFinanzasPanel.tsx');
 assert.doesNotMatch(ventas,/Iniciales históricas/);
 assert.doesNotMatch(read(front+'CobrosVentasPendientesPanel.tsx'),/NuevoVoucherInicialModal|Registrar inicial/);
 assert.match(read('database/migrations/196_fin_cuentas_declaradas_v1.sql'),/REVOKE[\s\S]*sp_fin_/i);
 assert.match(read('database/migrations/195_fin_unificar_iniciales_en_ventas_v2.sql'),/REVOKE ALL ON FUNCTION public\.sp_fin_opciones_registro_inicial_v1/);
});
test('cuotas vencidas se consultan y actualizan sin borrar obligaciones',()=>{
 const s=read(front+'CuotasVencidasPanel.tsx');
 assert.match(s,/listarCuotasVencidasFinanzas/);
 assert.match(s,/saldoCuota/);
 assert.match(s,/setInterval/);
});
test('cobro agrupado: importe automático, cuentas y evidencias múltiples',()=>{
 const s=read(front+'NuevoVoucherCuotaModal.tsx');
 for(const p of [/elegidas\.reduce/,/c\.tipo===tipo&&c\.moneda===moneda/,/type="file" multiple/,/crearConstanciaEfectivoCuotas/,/prepararCobroCuotas/,/idSolicitud:crypto\.randomUUID/])assert.match(s,p);
});
test('migración de cobro agrupado conserva destinos y códigos',()=>{
 const s=read('database/migrations/194_fin_cobro_cuotas_multiple_v2.sql');
 for(const p of [/pag_cobros_cuotas_destinos_v2/,/pag_cobros_cuotas_archivos_v2/,/PAG-CUO-/,/sp_fin_aplicar_pago_confirmado_v1/,/FOR UPDATE/,/ENABLE ROW LEVEL SECURITY/])assert.match(s,p);
});
