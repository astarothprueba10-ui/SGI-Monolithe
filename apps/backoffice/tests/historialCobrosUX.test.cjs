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
