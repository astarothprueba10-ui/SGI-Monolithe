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
