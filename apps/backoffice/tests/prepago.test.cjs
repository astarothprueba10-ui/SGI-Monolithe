const test=require('node:test');
const assert=require('node:assert/strict');
const {transicionesAtencion,revisionValida,filtrarAtenciones,indicadoresAtencion,importePrepago}=require('../src/types/prepago.ts');
test('transiciones coinciden con el procedimiento SQL',()=>{
 assert.deepEqual(transicionesAtencion('RECIBIDA'),['EN_REVISION','CANCELADA']);
 assert.deepEqual(transicionesAtencion('REQUIERE_INFORMACION'),['EN_REVISION','CANCELADA']);
 assert.deepEqual(transicionesAtencion('EN_REVISION'),['REQUIERE_INFORMACION','ATENDIDA','CANCELADA']);
 assert.deepEqual(transicionesAtencion('ATENDIDA'),[]);assert.deepEqual(transicionesAtencion('CANCELADA'),[]);
});
test('mensaje requerido salvo inicio de revision',()=>{
 assert.equal(revisionValida('EN_REVISION',''),true);assert.equal(revisionValida('ATENDIDA','  '),false);
 assert.equal(revisionValida('CANCELADA','x'.repeat(501)),false);assert.equal(revisionValida('REQUIERE_INFORMACION','Documento faltante'),true);
});
test('filtros y KPI de atenciones, sin sumar importes como ingresos',()=>{
 const items=[{codigoVenta:'VTA-1',idVenta:1,idSolicitud:'a',modalidad:'REDUCIR_PLAZO',estado:'RECIBIDA'},
 {codigoVenta:'VTA-2',idVenta:2,idSolicitud:'b',modalidad:'REDUCIR_CUOTA',estado:'EN_REVISION'}];
 assert.equal(filtrarAtenciones(items,'vta-2','TODOS').length,1);
 assert.equal(filtrarAtenciones(items,'reducir','RECIBIDA').length,1);
 assert.deepEqual(indicadoresAtencion(items),{total:2,recibidas:1,revision:1,informacion:0});
 assert.equal(importePrepago(null),'—');
});

test('validacion de abono y liquidacion',()=>{
 const {abonoValido}=require('../src/types/prepago.ts');
 assert.equal(abonoValido('REDUCIR_PLAZO','1000.01'),true);
 for(const monto of ['0','-1','2.999','1e3','', '1000000000000'])assert.equal(abonoValido('REDUCIR_CUOTA',monto),false);
 assert.equal(abonoValido('LIQUIDACION_TOTAL',''),true);
});

const {opcionesCuotas}=require('../src/utils/cuotasPrepago.ts');

const corte='2026-12-06';
const cuotas=[
 {numero:1,vencimiento:'2026-12-15',importe:2197.90,capital:1989.57,saldo:2197.90,abonado:0,estado:'PENDIENTE'},
 {numero:2,vencimiento:'2027-01-15',importe:2197.91,capital:2006.14,saldo:2197.91,abonado:0,estado:'PENDIENTE'},
 {numero:3,vencimiento:'2027-02-15',importe:2197.89,capital:2022.85,saldo:2197.89,abonado:0,estado:'PENDIENTE'}
];
test('selección de cuotas: suma exacta, adelanto separado y capital sin exceso',()=>{
 assert.deepEqual(opcionesCuotas(cuotas,corte,true).map(o=>o.importe),[2197.9,4395.81,6593.7]);
 assert.deepEqual(opcionesCuotas(cuotas,corte,false).map(o=>o.importe),[2197.9,4395.81]);
 assert.deepEqual(opcionesCuotas([cuotas[0],{...cuotas[1],estado:'PAGADA',saldo:0},{...cuotas[2],estado:'PARCIAL',saldo:100}],corte,true).map(o=>o.cantidad),[1]);
 assert.equal(opcionesCuotas(cuotas,'2027-02-15',true).length,0);
 assert.equal(opcionesCuotas([{...cuotas[0],estado:'SUSTITUIDA'}],corte,true).length,0);
});

test('bandeja monetaria separa comprobante verificado y ejecución aplicada',()=>{
 const {filtrarOperacionesPrepago,estadosOperacionPrepago}=require('../src/types/prepago.ts');
 const items=[{codigoVenta:'VTA-1',idSolicitud:'a',modalidad:'REDUCIR_PLAZO',estado:'VERIFICADA'},
 {codigoVenta:'VTA-2',idSolicitud:'b',modalidad:'REDUCIR_CUOTA',estado:'APLICADA'}];
 assert.equal(filtrarOperacionesPrepago(items,'','APLICADA').length,1);
 assert.equal(filtrarOperacionesPrepago(items,'vta-1','APLICADA').length,0);
 assert.notEqual(estadosOperacionPrepago.VERIFICADA,estadosOperacionPrepago.APLICADA);
 const fs=require('node:fs'),path=require('node:path');
 const panel=fs.readFileSync(path.join(__dirname,'../src/components/finance/AmortizacionesFinanzasPanel.tsx'),'utf8');
 assert.match(panel,/BandejaOperacionesPrepago/);
 assert.doesNotMatch(panel,/prepagoBackend\.diagnostico|DetallePrepago/);
});

test('finanzas no muestra consultas informativas',()=>{const fs=require('node:fs'),path=require('node:path');const panel=fs.readFileSync(path.join(__dirname,'../src/components/finance/AmortizacionesFinanzasPanel.tsx'),'utf8');assert.doesNotMatch(panel,/HistorialAtencionesPrepago|RevisarAtencionPrepago|Consultas de orientación/);});
