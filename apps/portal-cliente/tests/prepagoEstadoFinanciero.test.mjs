import test from 'node:test';
import assert from 'node:assert/strict';
import ts from 'typescript';
import {readFileSync} from 'node:fs';
const src=readFileSync(new URL('../src/utils/estadoFinancieroPrepago.ts',import.meta.url),'utf8');
const js=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.ESNext,target:ts.ScriptTarget.ES2020}}).outputText;
const {avanceCapital,saldoVersionado,liquidacionVersionada,progresoOperacion,destinoReintentoSeguro,textoAtencion}=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
const base={idPlan:2,estadoPlan:'ACTIVO',capitalContractual:25000,capitalPendiente:16416.73,interesesPendientes:400,saldoExigible:16816.73,inicialPorConciliar:0,pagosConfirmadosSinAplicar:0,versiones:[{idPlan:2,vigente:true,estado:'ACTIVO'}]};
test('avance y saldo toman capital y obligaciones de la version actual',()=>{
 assert.ok(Math.abs(avanceCapital(base)-34.33308)<0.000001);assert.equal(saldoVersionado(base),16816.73);
 assert.equal(avanceCapital({...base,capitalPendiente:null}),null);assert.equal(avanceCapital({...base,capitalPendiente:26000}),null);
});
test('liquidacion exige plan completado, sin saldo ni dinero sin imputar',()=>{
 const r={...base,estadoPlan:'COMPLETADO',capitalPendiente:0,interesesPendientes:0,saldoExigible:0,versiones:[{idPlan:2,vigente:true,estado:'COMPLETADO'}]};
 assert.equal(liquidacionVersionada(r),true);assert.equal(liquidacionVersionada({...r,pagosConfirmadosSinAplicar:1}),false);
 assert.equal(liquidacionVersionada({...r,estadoPlan:'ACTIVO'}),false);assert.equal(liquidacionVersionada({...r,versiones:[]}),false);
});
test('avance regular no inventa imputacion parcial ni diferencias de redondeo',()=>{
 const op={estadoPlan:'ACTIVO',financiamiento:{capitalFinanciado:100,numeroCuotas:2},cuotas:[
 {capital:50,montoCuota:55,abonadoConfirmado:55,saldoCuota:0,estadoCalculado:'PAGADA'},
 {capital:50,montoCuota:54,abonadoConfirmado:0,saldoCuota:54,estadoCalculado:'PENDIENTE'}]};
 assert.equal(progresoOperacion(op),50);assert.equal(progresoOperacion({...op,financiamiento:{capitalFinanciado:100.04,numeroCuotas:2}}),null);
 assert.equal(progresoOperacion({...op,cuotas:[op.cuotas[0],{...op.cuotas[1],abonadoConfirmado:10,saldoCuota:44,estadoCalculado:'PARCIAL'}]}),null);
});
test('reintento solo destino real de la misma version, nunca prepago',()=>{
 const ops=[{idVenta:1,idPlan:2,planActivo:true,saldoInicial:20,cuotas:[{idCuota:7,numero:1,saldo:40}]}];
 const v={idVenta:1,idPlan:2,idCuota:7,destino:'CUOTA',estadoVoucher:'RECHAZADO'};
 assert.equal(destinoReintentoSeguro(v,ops).idCuota,7);
 for(const x of [{idPlan:1},{idCuota:6},{destino:'PREPAGO'},{idPlan:null},{estadoVoucher:'APROBADO'}])assert.equal(destinoReintentoSeguro({...v,...x},ops),undefined);
});
test('resumen de atencion no se presenta como comprobante ni cotizacion',()=>{
 const t=textoAtencion({idSolicitud:'test',modalidad:'LIQUIDACION_TOTAL',montoReferencial:null,estado:'RECIBIDA',versionRevision:1,actualizadoEn:'2026-12-06',mensajeFinanzas:null},'VTA-TEST');
 assert.match(t,/No constituye contrato, cotización vinculante, recibo ni constancia de pago/);assert.match(t,/Por evaluar/);
});
