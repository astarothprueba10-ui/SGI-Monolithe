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
  assert.match(finance,/<IncidenciasFinanzasPanel/);
  assert.doesNotMatch(finance,/id:'conciliacion_integral'/);
  assert.match(panel,/estadoInicial="PENDIENTE" fijarEstado/);
  assert.match(panel,/estadoInicial="CONCILIADO" fijarEstado/);
  assert.match(panel,/estadoInicial="REQUIERE_REVISION" fijarEstado/);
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
