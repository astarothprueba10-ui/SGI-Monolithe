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
