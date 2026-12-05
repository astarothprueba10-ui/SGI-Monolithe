const {test}=require('node:test');
const assert=require('node:assert/strict');
const {readFileSync}=require('node:fs');
const {resolve}=require('node:path');
const read=p=>readFileSync(resolve(__dirname,'../../..',p),'utf8');
const front='apps/backoffice/src/';
const fin=front+'components/finance/';
const db='database/migrations/';
test('alta de iniciales exclusivamente comercial; finanzas conserva revisión',()=>{
 const v=read(fin+'CobrosVentasPendientesPanel.tsx');
 assert.doesNotMatch(v,/NuevoVoucherInicialModal|Registrar inicial/);
 assert.match(v,/crmBackend\.conciliarCobroVenta/);
 const c=read('services/core-service/src/main/java/monolithe/core_service/controller/CrmVentaController.java');
 assert.doesNotMatch(c,/@PostMapping\("\/finanzas\/ventas\/iniciales\/registrar"\)/);
});
test('declaración comercial de cuenta obligatoria y compatible sin confirmar dinero',()=>{
 const s=read(front+'pages/Sales.tsx');
 assert.match(s,/idCuentaFinanciera:p.idCuentaFinanciera/);
 assert.match(s,/idCuentaFinanciera:importe>0\?formCuenta:null/);
 assert.match(read(front+'components/sales/FormalizacionMultiplePanel.tsx'),/idCuentaFinanciera:importe>0\?d.idCuentaFinanciera:null/);
 const sql=read(db+'196_fin_cuentas_declaradas_v1.sql');
 assert.match(sql,/p_cuenta IS NULL OR p_cuenta<=0 THEN RAISE EXCEPTION/);
 assert.match(sql,/fn_fin_cuenta_cuota_compatible_v2/);
 assert.match(sql,/sales.create/);
 assert.match(sql,/id_cuenta_declarada<>p_cuenta/);
});
test('todas las bandejas financieras exponen cuenta y filtro remoto',()=>{
 for(const p of ['CobrosVentasPendientesPanel','SeparacionVouchersPanel','ConciliacionesSeparacionPanel','ReservasVencidasPanel','VouchersCuotasPanel','CuotasVencidasPanel']){
  const s=read(fin+p+'.tsx');
  assert.match(s,/<TH>Cuenta receptora<\/TH>/,p);
  assert.match(s,/idCuenta:filtros\.cuenta\|\|undefined/,p);
  assert.match(s,/mostrarCuenta/,p);
  assert.match(s,/setCuentas\(.*cuentasFiltro/,p);
 }
 const h=read(front+'pages/Finance.tsx');
 assert.ok(h.indexOf("nombre:'Operaciones registradas'")<h.indexOf("nombre:'Pagos confirmados'"));
 assert.match(h,/idCuenta:cuenta\|\|undefined/);
 assert.match(h,/<TH>Cuenta receptora<\/TH>/);
 assert.doesNotMatch(h,/>Limpiar filtros</);
 const f=read(fin+'FiltrosSeparacion.tsx');
 assert.match(f,/f.setCuenta\(''\)/);
 assert.match(f,/RefreshCwIcon/);
});
test('consultas remotas filtran antes de paginar y vencimientos sin cobros no inventan cuentas',()=>{
 const s=read(db+'197_fin_filtros_cuentas_receptoras_v1.sql');
 for(const p of ['sp_fin_ventas_cobros_filtros_v2','sp_fin_vouchers_separacion_filtros_v3','sp_fin_conciliaciones_separacion_filtros_v3','sp_fin_historial_cobros_v2','sp_fin_listar_vouchers_destino_v2'])assert.match(s,new RegExp(p));
 assert.match(s,/p_cuenta IS NULL OR b\."idCuentaReceptora"=p_cuenta/);
 const v=read(db+'198_fin_vencimientos_cuentas_receptoras_v1.sql');
 assert.match(v,/p_metodo='TODOS' AND p_cuenta IS NULL/);
 assert.match(v,/pag_cobros_cuotas_destinos_v2/);
 assert.match(v,/FROM base ORDER BY fecha_vencimiento,id_cuota LIMIT/);
});
