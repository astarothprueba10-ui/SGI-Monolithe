const test = require('node:test');
const assert = require('node:assert/strict');
const fs = require('node:fs');
const path = require('node:path');
const read = file => fs.readFileSync(path.join(__dirname,'../src',file),'utf8');
const finance=read('pages/Finance.tsx');
const panel=read('components/finance/SeparacionesFinanzasPanel.tsx');
test('separaciones se agrupa sin retirar operaciones financieras pendientes',()=>{
  assert.match(finance,/id:'separaciones',label:'Separaciones'/);
  assert.doesNotMatch(finance,/id:'(reservas_vencidas|vouchers_separaciones|conciliaciones_separaciones)'/);
  assert.doesNotMatch(finance,/<IncidenciasFinanzasPanel/);
  assert.doesNotMatch(finance,/id:'conciliacion_integral'/);
  assert.match(panel,/estadoInicial="PENDIENTE" fijarEstado/);
  assert.match(panel,/estadoInicial="CONCILIADO" fijarEstado/);
  assert.match(panel,/<ReservasVencidasPanel/);
});
test('paneles mantienen permisos y operaciones existentes',()=>{
  const voucher=read('components/finance/SeparacionVouchersPanel.tsx');
  const conc=read('components/finance/ConciliacionesSeparacionPanel.tsx');
  assert.match(voucher,/crmBackend\.revisarVoucherSeparacion/);
  assert.match(voucher,/permission="finance.edit"/);
  assert.match(conc,/<ConciliarPagoSeparacionModal/);
  assert.match(conc,/permission="finance.edit"/);
  assert.match(conc,/CUENTA DEMO/);
  for(const name of ['SeparacionVouchersPanel','ConciliacionesSeparacionPanel','ReservasVencidasPanel']){
    const source=read('components/finance/'+name+'.tsx');
    assert.match(source,/<Pagination /);
    assert.match(source,/columnWidths=\{/);
  }
});

test('todos los comprobantes primero y seleccionado inicialmente',()=>{
  assert.ok(panel.indexOf("id: 'comprobantes'")<panel.indexOf("id: 'por_revisar'"));
  assert.match(panel,/useState<Vista>\('comprobantes'\)/);
  assert.ok(panel.includes("vista !== 'vencidas' && <p"));
});
test('busqueda dinamica y sin avisos redundantes',()=>{
  for(const name of ['SeparacionVouchersPanel','ConciliacionesSeparacionPanel','ConciliacionIntegralPanel']){
    const source=read('components/finance/'+name+'.tsx');
    assert.match(source,name==='ConciliacionIntegralPanel'?/<SearchInput/:/<FiltrosSeparacion/);
    assert.match(source,/window\.setTimeout/);
    assert.match(source,/350\)/);
    assert.match(source,/window\.clearTimeout/);
    assert.doesNotMatch(source,/<Button[^>]*type="submit"[^>]*>\s*Buscar/);
    assert.doesNotMatch(source,/title="Buscar"/);
  }
  const conc=read('components/finance/ConciliacionesSeparacionPanel.tsx');
  assert.doesNotMatch(conc,/Los movimientos vinculados a cuentas DEMO/);
  assert.match(conc,/CUENTA DEMO/);
  const ventas=read('components/finance/CobrosVentasPendientesPanel.tsx');
  assert.doesNotMatch(ventas,/Revisión documental y conciliación son pasos distintos/);
  for(const action of ['>Aprobar y conciliar</Button>','Observar','Evidencia de la observación (opcional)'])assert.ok(ventas.includes(action));
});

test('filtros de separaciones y columnas segun la vista',()=>{
 for(const name of ['SeparacionVouchersPanel','ConciliacionesSeparacionPanel','ReservasVencidasPanel']){
   const s=read('components/finance/'+name+'.tsx');
   assert.match(s,/<FiltrosSeparacion/);
   assert.match(s,/metodo:filtros.metodo,desde:filtros.desde,hasta:filtros.hasta/);
   assert.match(s,/Proyecto \/ lote/);
 }
 assert.doesNotMatch(read('components/finance/ReservasVencidasPanel.tsx'),/Requiere revisión financiera/);
 assert.doesNotMatch(read('components/finance/ConciliacionesSeparacionPanel.tsx'),/Conciliado \(demo\)/);
 assert.match(read('components/finance/ConciliacionesSeparacionPanel.tsx'),/mostrarAccion&&<TH>Acción/);
 assert.match(finance,/const moneda='PEN'/);
 assert.doesNotMatch(finance,/setMoneda/);
});

test('barra compacta compartida, estado solo en todos los comprobantes y reset por icono',()=>{
 const barra=read('components/finance/FiltrosSeparacion.tsx');
 assert.match(barra,/<SearchInput/);
 assert.ok(barra.indexOf('<SearchInput')<barra.indexOf('aria-label="Método de pago"'));
 assert.ok(barra.indexOf('aria-label="Método de pago"')<barra.indexOf('{estado}'));
 assert.match(barra,/<div className="flex flex-wrap items-center gap-3">\{fechas\}<\/div>/);
 assert.doesNotMatch(barra,/!estado&&!tipoAbono&&fechas/);
 assert.match(barra,/RefreshCwIcon/);
 assert.match(barra,/aria-label="Restablecer filtros y recargar"/);
 assert.match(barra,/f.setMetodo\('TODOS'\);f.setCuenta\(''\);f.setDesde\(''\);f.setHasta\(''\);/);
 assert.match(barra,/onReset\(\)/);
 for(const name of ['SeparacionVouchersPanel','ConciliacionesSeparacionPanel','ReservasVencidasPanel']){
  const s=read('components/finance/'+name+'.tsx');
  assert.doesNotMatch(s,/>\s*Actualizar\s*<\/Button>/);
  assert.match(s,/onReset=\{\(\)=>\{/);
  assert.match(s,/setRevision\(n=>n\+1\)/);
  if(name==='SeparacionVouchersPanel')assert.match(s,/estado=\{!fijarEstado\?/);
  else assert.doesNotMatch(s,/estado=\{/);
 }
});

test('proyecto entre buscador y metodo, con filtro remoto y reset',()=>{
 const barra=read('components/finance/FiltrosSeparacion.tsx');
 assert.ok(barra.indexOf('<SearchInput')<barra.indexOf('aria-label="Proyecto"'));
 assert.ok(barra.indexOf('aria-label="Proyecto"')<barra.indexOf('aria-label="Método de pago"'));
 assert.match(barra,/f\.setProyecto\(''\)/);
 for(const name of ['SeparacionVouchersPanel','ConciliacionesSeparacionPanel','ReservasVencidasPanel']){
  const s=read('components/finance/'+name+'.tsx');
  assert.match(s,/idProyecto:filtros\.proyecto\|\|undefined/);
  assert.match(s,/filtros\.hasta,filtros\.proyecto,filtros\.cuenta,filtros\.invalido/);
  assert.match(s,/filtros\.setProyectos/);
 }
 const sql=fs.readFileSync(path.resolve(__dirname,'../../../database/migrations/185_fin_proyecto_filtros_separaciones_v2.sql'),'utf8');
 assert.equal((sql.match(/pr\.id_proyecto=p_proyecto/g)||[]).length,5);
 assert.equal((sql.match(/'proyectos',\(SELECT/g)||[]).length,3);
});

test('ventas con filtros y revision dentro del detalle',()=>{
 const s=read('components/finance/CobrosVentasPendientesPanel.tsx');
 assert.match(s,/tipoAbono=\{<Select/);
 assert.match(s,/idProyecto:filtros\.proyecto/);
 assert.match(s,/<TH>Revisión<\/TH><TH align="center">Acción<\/TH>/);
 assert.match(s,/label="Ver detalle del cobro"/);
 assert.match(s,/detalleVenta,'APROBAR'/);
 assert.match(s,/detalleVenta,'OBSERVAR'/);
 assert.match(read('components/finance/ReservasVencidasPanel.tsx'),/<TH>Cliente<\/TH>/);
 assert.match(read('components/finance/SeparacionVouchersPanel.tsx'),/showOverflowHint=\{false\}/);
 assert.match(finance,/Operaciones registradas/);
 assert.match(finance,/Pagos anulados/);
});

test('ventas y separaciones centralizan acciones en el detalle',()=>{
 const v=read('components/finance/CobrosVentasPendientesPanel.tsx');
 const s=read('components/finance/SeparacionVouchersPanel.tsx');
 for(const source of [v,s]){
  assert.match(source,/<TD align="center"><IconButton icon=\{EyeIcon\}/);
  assert.match(source,/<TH align="center">Acción<\/TH>/);
  assert.doesNotMatch(source,/MenuCobro|Más acciones del cobro/);
  assert.match(source,/Ver comprobante original/);
 }
 const fila=s.slice(s.indexOf('{items.map(row'),s.indexOf('</TR>',s.indexOf('{items.map(row')));
 assert.doesNotMatch(fila,/setApprovingItem|setRejectingItem/);
 assert.match(s,/detalle\?\.estado_voucher==='PENDIENTE'&&<Gate permission="finance.edit">/);
 assert.match(s,/setApprovingItem\(detalle\);setDetalle\(null\)/);
 assert.match(s,/setRejectingItem\(detalle\)/);
 assert.match(v,/detalleVenta\.comprobantes===1&&!detalleVenta\.subsanacionPendiente/);
 assert.match(v,/empezar\(detalleVenta,'CONCILIAR'\)/);
 assert.match(v,/Aprobar y conciliar/);
});

test('aprobacion y conciliacion en la misma operacion y bloqueo contractual',()=>{
 const s=read('components/finance/CobrosVentasPendientesPanel.tsx');
 assert.match(s,/const esConciliar=accion!=='OBSERVAR'/);
 assert.doesNotMatch(s,/crmBackend\.revisarComprobanteVenta\(/);
 assert.doesNotMatch(s,/crmBackend\.revisarDesgloseVenta\(/);
 const c=read('components/sales/ContratosPendientesPanel.tsx');
 assert.match(c,/habilitadoFinanzas===true&&<Gate permission="sales.edit"/);
 assert.match(c,/contrato.habilitadoFinanzas!==true \|\| documentoRevisado/);
 const sql=fs.readFileSync(path.resolve(__dirname,'../../../database/migrations/187_fin_validacion_previa_contrato_v1.sql'),'utf8');
 assert.match(sql,/fn_fin_venta_lista_contrato_v1/);
 assert.match(sql,/sp_fin_confirmar_cobro_venta_v2/);
 assert.match(sql,/sp_fin_aplicar_inicial_precontrato_v1/);
});

test('subsanacion comercial conserva evidencia y bloquea aprobacion pendiente',()=>{
 const s=read('components/sales/SubsanacionesVentaPanel.tsx');
 assert.match(s,/crmBackend\.subsanarComprobanteVenta/);
 assert.match(s,/Enviar a Finanzas/);
 const f=read('components/finance/CobrosVentasPendientesPanel.tsx');
 assert.match(f,/!detalleVenta\.subsanacionPendiente/);
 const sql=fs.readFileSync(path.resolve(__dirname,'../../../database/migrations/188_crm_subsanacion_comercial_venta_v1.sql'),'utf8');
 for(const marker of ['comprobante_anterior','fn_crm_puede_subsanar_venta_v1','ENABLE ROW LEVEL SECURITY','SUBSANACION_PENDIENTE','validacion_previa_requerida'])assert.ok(sql.includes(marker));
 assert.doesNotMatch(sql,/DELETE FROM storage\.objects/i);
});

test('resumen CRM compacto y formulario receptor por tipo',()=>{
 const crm=read('pages/Crm.tsx');
 const resumen=read('components/crm/ResumenOperaciones.tsx');
 const util=read('utils/situacionComercial.ts');
 const cuenta=read('components/finance/CuentasReceptorasPanel.tsx');
 assert.match(crm,/<ResumenOperaciones situacion=\{lead.situacionComercial\}/);
 assert.match(crm,/<ResumenOperaciones situacion=\{buyer.situacionComercial\}/);
 assert.match(resumen,/truncate whitespace-nowrap/);
 assert.match(resumen,/title=\{resumen.detalle\}/);
 assert.match(util,/Finanzas \(/);
 assert.match(cuenta,/type="radio" name="tipo-cuenta-receptora"/);
 assert.match(cuenta,/form.tipo==='BANCO'&&<label/);
 assert.match(cuenta,/form.tipo!=='CAJA'&&<label/);
 assert.match(cuenta,/Celular asociado a Yape y Plin/);
 assert.match(cuenta,/form.tipo==='BILLETERA_DIGITAL'\?<Input className="mt-1" value="PEN — Soles" readOnly/);
});

test('cuentas receptoras requieren MFA y baja logica',()=>{
 const s=read('components/finance/CuentasReceptorasPanel.tsx');
 assert.match(s,/icon=\{c.activa\?PowerOffIcon:PowerIcon\}/);
 assert.doesNotMatch(s,/Trash2Icon/);
 assert.match(s,/crmBackend\.gestionarCuentaReceptora/);
 assert.match(s,/crmBackend\.desactivarCuentaReceptora/);
 assert.match(s,/autoComplete="one-time-code"/);
 assert.match(s,/setCodigo\(''\)/);
 const api=read('services/crmBackend.ts');
 assert.match(api,/authSecuredApi\.post<CrmCuentaReceptoraCreada>\('\/financing-mfa\/cuentas-receptoras'/);
});

test('auditoria de cuentas admite alta y baja sin repetir accion',()=>{
 const sql=fs.readFileSync(path.resolve(__dirname,'../../../database/migrations/191_fin_cuentas_receptoras_auditoria_eventos_v1.sql'),'utf8');
 assert.match(sql,/CREATE UNIQUE INDEX ux_fin_cuentas_receptoras_evento_v1\s+ON public\.fin_cuentas_receptoras_auditoria_v1\(id_cuenta_financiera,accion\)/);
 assert.match(sql,/DROP INDEX public\.ux_fin_cuentas_receptoras_alta_v1/);
 assert.doesNotMatch(sql,/DELETE FROM|UPDATE public\.|TRUNCATE|GRANT /i);
});

test('administracion reversible de cuentas y auditoria por operacion',()=>{
 const s=read('components/finance/CuentasReceptorasPanel.tsx');
 for(const x of ['PencilIcon','reactivarCuentaReceptora','tieneMovimientos','administracion','quitarCci','INACTIVAS'])assert.ok(s.includes(x));
 const sql=fs.readFileSync(path.resolve(__dirname,'../../../database/migrations/192_fin_administracion_cuentas_receptoras_v2.sql'),'utf8');
 for(const x of ['CUENTA_CON_MOVIMIENTOS','REACTIVACION_CUENTA','EDICION_CUENTA','campos_modificados','p_revision IS DISTINCT FROM','WHERE accion=\'CREACION_CUENTA\'','t.xmin::text::numeric']) assert.ok(sql.includes(x),x);
 assert.doesNotMatch(sql,/DELETE FROM public\.fin_cuentas_financieras/i);
});
