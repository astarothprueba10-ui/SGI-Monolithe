const test=require('node:test'),assert=require('node:assert/strict'),fs=require('node:fs'),path=require('node:path');
const read=p=>fs.readFileSync(path.join(__dirname,'../src',p),'utf8');
test('navegación financiera de cuatro pestañas y recuperación excepcional',()=>{
 const f=read('pages/Finance.tsx');
 for(const id of ['movimientos','separaciones','ventas','cuotas'])assert.ok(f.includes("id:'"+id+"'"));
 assert.doesNotMatch(f,/id:'(imputaciones|conciliacion_integral|cuentas_receptoras)'/);
 assert.doesNotMatch(f,/<IncidenciasFinanzasPanel/);
 assert.match(read('components/financing/CarteraFinanciamientoPanel.tsx'),/<CuentasReceptorasPanel/);
});
test('confirmación exige cuenta receptora y aplica destino en SQL',()=>{
 const m=read('components/finance/RevisarVoucherCuotaModal.tsx');
 assert.match(m,/confirmo&&cuentaValida/);
 assert.match(m,/idCuentaFinanciera:aprobar\?Number\(cuenta\)/);
 const sql=fs.readFileSync(path.resolve(__dirname,'../../../database/migrations/180_fin_confirmacion_automatica_financiamiento_v1.sql'),'utf8');
 for(const marker of ['sp_finanzas_revisar_voucher_financiamiento_v2','sp_fin_aplicar_pago_confirmado_v1','INSERT INTO public.fin_movimientos','CUENTA_NO_APTA','CONCILIACION_CONFLICTO','REVOKE ALL ON FUNCTION'])assert.ok(sql.includes(marker));
});

test('separaciones confirma ingreso sin una segunda acción ordinaria',()=>{
 const v=read('components/finance/SeparacionVouchersPanel.tsx');
 assert.match(v,/idCuentaFinanciera:Number\(cuenta\)/);
 const sql=fs.readFileSync(path.resolve(__dirname,'../../../database/migrations/181_fin_confirmacion_separaciones_incidencias_v1.sql'),'utf8');
 assert.match(sql,/sp_finanzas_revisar_voucher_separacion_v1/);
 assert.match(sql,/sp_finanzas_conciliar_pago_confirmado_v1/);
 assert.match(sql,/AUTOAPROBACION_DENEGADA/);
 for(const name of ['SeparacionesFinanzasPanel','VentasFinanzasPanel','CuotasFinanzasPanel'])assert.doesNotMatch(read('components/finance/'+name+'.tsx'),/<ConciliacionIntegralPanel/);
});

test('cajas y billeteras exigen autorización y auditoría',()=>{
 const p=read('components/finance/CuentasReceptorasPanel.tsx');
 assert.match(p,/crearCuentaNoBancaria/);
 assert.match(p,/BILLETERA_DIGITAL/);
 const sql=fs.readFileSync(path.resolve(__dirname,'../../../database/migrations/182_fin_configurar_cajas_billeteras_v1.sql'),'utf8');
 assert.match(sql,/fn_fin_gerencia_configura_cuentas_v1/);
 assert.match(sql,/fin_cuentas_receptoras_auditoria_v1/);
 assert.match(sql,/REVOKE ALL ON FUNCTION/);
});

test('observaciones privadas, no adjuntar comprobantes desde finanzas',()=>{
 const p=read('components/finance/CobrosVentasPendientesPanel.tsx');
 assert.doesNotMatch(p,/Adjuntar evidencia faltante|subirComprobanteFaltanteVenta|Aprobar soporte/);
 assert.match(p,/Evidencia de la observación \(opcional\)/);
 assert.match(p,/observarCobroVenta/);
 assert.match(p,/Historial de observaciones/);
 const sql=fs.readFileSync(path.resolve(__dirname,'../../../database/migrations/183_fin_observaciones_venta_evidencia_v1.sql'),'utf8');
 assert.match(sql,/ENABLE ROW LEVEL SECURITY/);
 assert.match(sql,/ventas\/observaciones\/v-/);
 assert.doesNotMatch(sql,/INSERT INTO public\.(ven_ventas_comprobantes|pag_pagos|fin_movimientos)/i);
});
