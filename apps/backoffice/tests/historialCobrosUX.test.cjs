const test=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');
const path=require('node:path');
const ui=fs.readFileSync(path.join(__dirname,'../src/pages/Finance.tsx'),'utf8');
const api=fs.readFileSync(path.join(__dirname,'../src/services/crmBackend.ts'),'utf8');
test('filtros remotos y céntimos',()=>{
  assert.match(ui,/listarHistorialCobros\(\{busqueda:consulta,concepto,estado,desde:/);
  assert.match(ui,/minimumFractionDigits:2,maximumFractionDigits:2/);
  assert.match(api,/\/crm\/finanzas\/historial-cobros/);
});
test('detalle de sólo lectura con comprobantes autorizados',()=>{
  assert.match(ui,/prepararLecturaVoucherSeparacion\(item.idVoucher\)/);
  assert.match(ui,/prepararLecturaVoucherCuota\(item.idVoucher\)/);
  assert.match(ui,/No modifica ni aplica pagos/);
  assert.doesNotMatch(ui,/crmBackend\.(revisarVoucher|aplicarPago|conciliar)/);
});

test('historial conserva privilegios mínimos del usuario JDBC',()=>{
  const root=path.resolve(__dirname,'../../..');
  const service=fs.readFileSync(path.join(root,'services/core-service/src/main/java/monolithe/core_service/service/CrmVentaService.java'),'utf8');
  const migration=fs.readFileSync(path.join(root,'database/migrations/177_fin_historial_cobros_v1.sql'),'utf8');
  assert.match(service,/SELECT sgi_finanzas_privado\.sp_fin_historial_cobros_v1\(/);
  assert.match(migration,/fn_usuario_tiene_permiso_seguridad\(p_actor,'finance.view'/);
  assert.match(migration,/REVOKE ALL ON FUNCTION[\s\S]*FROM PUBLIC, anon, authenticated, service_role/);
  assert.doesNotMatch(migration,/GRANT SELECT/i);
});

test('historial usa tabla con desplazamiento y paginación común',()=>{
  assert.match(ui,/<Table(?: showOverflowHint=\{false\})? columnWidths=\{\[/);
  assert.match(ui,/<Pagination page=\{datos.pagina\} pageSize=\{TAMANO_PAGINA\}/);
  assert.match(ui,/tamano:TAMANO_PAGINA/);
  assert.match(ui,/<TH>Fecha<\/TH><TH>Pago \/ cliente<\/TH><TH>Concepto<\/TH><TH>Proyecto \/ lote<\/TH><TH>Método<\/TH>/);
  assert.doesNotMatch(ui,/<TH align="right">Aplicado/);
  assert.doesNotMatch(ui,/<TH>Estado \/ voucher<\/TH>/);
});
test('detalle diferencia separación y efectivo, conserva comprobante',()=>{
  assert.match(ui,/detalle.tipo==='SEPARACION'\?\[\['Código de reserva',detalle.reserva\]\]/);
  assert.match(ui,/esEfectivo\(detalle.metodoPago\)\?'No aplica'/);
  assert.match(ui,/Importe aplicado a venta/);
  assert.match(ui,/\['Estado del voucher',detalle.estadoVoucher\]/);
});

test('historial unifica columnas, conceptos y filtros financieros',()=>{
  assert.match(ui,/CONTADO:'Contado'\};/);
  assert.match(ui,/item.origen==='DECLARADO_VENTA'/);
  assert.ok(ui.indexOf('title="Pagos confirmados por mes"')<ui.indexOf('title="Historial de cobros"'));
  assert.doesNotMatch(ui,/No es un libro contable/);
});

test('códigos visibles conservan referencias históricas y no simulan pagos',()=>{
  assert.match(ui,/Pendiente de conciliación/);
  assert.doesNotMatch(ui,/>Declarado<\/span>/);
  assert.match(ui,/item.codigoVisible\?\?item.codigo/);
  assert.doesNotMatch(ui,/Código original del pago/);
  assert.doesNotMatch(ui,/Código original del voucher/);
  const root=path.resolve(__dirname,'../../..');
  const sql=fs.readFileSync(path.join(root,'database/migrations/179_fin_historial_nomenclatura_visible_v1.sql'),'utf8');
  assert.match(sql,/CASE WHEN c\."idPago" IS NOT NULL THEN 'PAG-'/);
  assert.match(sql,/CASE WHEN c\."idVoucher" IS NOT NULL THEN 'VOU-'/);
  assert.match(sql,/greatest\(6,length\(c\."idPago"::text\)\)/);
  assert.match(sql,/b\."codigoVisible",b\."comprobanteVisible"/);
  assert.doesNotMatch(sql,/\bUPDATE\s+public\.|\bINSERT\s+INTO\s+public\./i);
});
