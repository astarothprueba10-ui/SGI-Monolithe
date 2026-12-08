import test from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';

const read = (p) => readFileSync(new URL(p,import.meta.url),'utf8');
const separaciones=read('../src/components/finance/SeparacionesFinanzasPanel.tsx');
const fin187=read('../../../database/migrations/187_fin_validacion_previa_contrato_v1.sql');
const fin195=read('../../../database/migrations/195_fin_unificar_iniciales_en_ventas_v2.sql');
const panel=read('../src/components/finance/CobrosVentasPendientesPanel.tsx');
const reservas=read('../src/components/finance/ReservasVencidasPanel.tsx');
const page=read('../src/pages/Finance.tsx');
const api=read('../src/services/crmBackend.ts');
const ctrl=read('../../../services/core-service/src/main/java/monolithe/core_service/controller/CrmVentaController.java');
const srv=read('../../../services/core-service/src/main/java/monolithe/core_service/service/CrmVentaService.java');
const fin136=read('../../../database/migrations/136_fin_revision_documental_cobros_venta_v1.sql');
const fin137=read('../../../database/migrations/137_fin_conciliacion_cobros_venta_v1.sql');
const fin138=read('../../../database/migrations/138_fin_bandejas_lectura_cobros_reservas_v1.sql');

test('Finanzas verifica evidencia y cuenta real antes de confirmar, con observación independiente',()=>{
  assert.match(page,/id:'separaciones'/);
  assert.match(page,/subtab==='separaciones'&&<SeparacionesFinanzasPanel/);
  assert.match(separaciones,/vista === 'vencidas' && <ReservasVencidasPanel/);
  assert.match(panel,/revisados\.includes\(seleccion\.idVenta\)/);
  assert.match(panel,/crmBackend\.observarCobroVenta/);
  assert.match(panel,/esConciliar&&seleccion\.subsanacionPendiente/);
  assert.match(panel,/!confirmado/);
  // La cuenta no solo debe existir: debe ser compatible con el medio y coincidir con la declarada.
  const guardia = /cuentas\?\.cuentas\.some\(c=>c\.idCuenta===Number\(idCuenta\)&&c\.tipo===tipoCuentaVenta\(\(seleccion\?\?detalleDocumento\?\.venta\)\?\.metodoPago\?\?''\)&&\(!\(seleccion\?\?detalleDocumento\?\.venta\)\?\.idCuentaDeclarada\|\|c\.idCuenta===\(seleccion\?\?detalleDocumento\?\.venta\)\?\.idCuentaDeclarada\)\)/g;
  const coincidencias=panel.match(guardia)??[];
  assert.ok(coincidencias.length>=3,'La validación debe proteger ambos envíos y el botón de confirmación');
  const tipo=panel.match(/const tipoCuentaVenta=\(m:string\)=>(\{[^\n]+\});/);
  assert.ok(tipo);
  const evaluar=new Function('cuentas','idCuenta','seleccion','detalleDocumento',
    'const tipoCuentaVenta=(m)=>'+tipo[1]+';return '+coincidencias[0]);
  const cuentas={cuentas:[{idCuenta:1,tipo:'BANCO'},{idCuenta:2,tipo:'BANCO'},{idCuenta:3,tipo:'CAJA'}]};
  const venta={metodoPago:'Transferencia',idCuentaDeclarada:1};
  for(const [seleccion,detalle] of [[venta,null],[null,{venta}]]){
    assert.equal(evaluar(cuentas,'1',seleccion,detalle),true);
    assert.equal(evaluar(cuentas,'2',seleccion,detalle),false);
    assert.equal(evaluar(cuentas,'3',seleccion,detalle),false);
    assert.equal(evaluar(cuentas,'99',seleccion,detalle),false);
    assert.ok(!evaluar(null,'1',seleccion,detalle));
  }
  assert.equal(evaluar(cuentas,'3',{metodoPago:'Efectivo',idCuentaDeclarada:3},null),true);
  assert.equal(evaluar(cuentas,'3',{metodoPago:'Transferencia',idCuentaDeclarada:3},null),false);
  assert.match(panel,/crmBackend\.conciliarCobroVenta/);
  assert.match(panel,/cuentas\.cuentas\.length===0/);
  assert.match(panel,/No existe una cuenta receptora real habilitada/);
  assert.match(panel,/window\.open\('about:blank','_blank'\)/);
  assert.match(api,/obtenerComprobanteVentaFinanzas/);
  assert.match(api,/\/crm\/finanzas\/ventas\/\$\{idVenta\}\/conciliar/);
  assert.match(ctrl,/hasAuthority\('finance.view'\) and hasAuthority\('finance.edit'\)/);
  assert.match(srv,/sgi_finanzas_privado\.sp_fin_confirmar_cobro_venta_v2/);
  assert.match(fin187,/AUTOAPROBACION_DENEGADA/);
  assert.match(fin187,/REFERENCIA_DUPLICADA/);
  assert.match(fin195,/REFERENCIA_DUPLICADA/);
  assert.match(fin195,/INSERT INTO public\.fin_movimientos/);
});

test('SQL preserva auditoría, segregación de funciones y coherencia bancaria',()=>{
  assert.match(fin136,/fin_revisiones_comprobantes_venta_v1/);
  assert.match(fin136,/ENABLE ROW LEVEL SECURITY/);
  assert.match(fin136,/p_actor=v_m\.id_usuario_registro/);
  assert.match(fin136,/dineroConfirmado',FALSE/);
  assert.match(fin136,/comprobantes requieren desglose/);
  assert.match(fin137,/v_cta\.codigo_cuenta ILIKE 'DEMO-%'/);
  assert.match(fin137,/p_actor=v_m\.id_usuario_registro/);
  assert.match(fin137,/REFERENCIA_DUPLICADA/);
  assert.match(fin137,/INSERT INTO public\.pag_pagos/);
  assert.match(fin137,/INSERT INTO public\.pag_vouchers/);
  assert.match(fin137,/INSERT INTO public\.fin_movimientos/);
  assert.match(fin137,/sp_fin_aplicar_pago_confirmado_v1/);
  assert.match(fin138,/sp_fin_cuentas_venta_receptoras_v1/);
  assert.match(fin138,/sp_fin_reservas_vencidas_revision_v1/);
  assert.match(reservas,/El vencimiento comercial no devuelve dinero ni reactiva la separación/);
  assert.match(reservas,/Los pagos y comprobantes se conservan/);
  const fin156=read('../../../database/migrations/156_separaciones_anulacion_plazo_vencido.sql');
  assert.match(fin156,/ANULACION_PLAZO_VENCIDO/);
  assert.match(fin156,/pagosConservados',true/);
  const caducidad=fin156.split('AS '+ '$expire' + '$')[1].split('$expire'+'$;')[0];
  assert.doesNotMatch(caducidad,/UPDATE public\.pag_(pagos|vouchers)/i);
  assert.match(caducidad,/UPDATE public\.inm_lotes SET id_estado_lote=v_disponible/);
  assert.doesNotMatch(reservas,/sp_caducar_separaciones_vencidas\(/);
});
