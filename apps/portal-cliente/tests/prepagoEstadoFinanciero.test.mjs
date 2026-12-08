import test from 'node:test';
import assert from 'node:assert/strict';
import ts from 'typescript';
import {readFileSync} from 'node:fs';
const src=readFileSync(new URL('../src/utils/estadoFinancieroPrepago.ts',import.meta.url),'utf8');
const seq=ts.transpileModule(readFileSync(new URL('../src/utils/secuenciaCuotas.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.ESNext,target:ts.ScriptTarget.ES2020}}).outputText;
const seqUrl='data:text/javascript;base64,'+Buffer.from(seq).toString('base64');
const {siguienteCuota,modalidadCuota,fechaDMY}=await import(seqUrl);
const js=ts.transpileModule(src,{compilerOptions:{module:ts.ModuleKind.ESNext,target:ts.ScriptTarget.ES2020}}).outputText.replace('./secuenciaCuotas',seqUrl);
const {avanceCapital,saldoVersionado,liquidacionVersionada,progresoOperacion,destinoReintentoSeguro,textoAtencion,rechazosAccionables}=await import('data:text/javascript;base64,'+Buffer.from(js).toString('base64'));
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

const fuenteCuotas=readFileSync(new URL('../src/utils/cuotasPrepago.ts',import.meta.url),'utf8');
const jsCuotas=ts.transpileModule(fuenteCuotas,{compilerOptions:{module:ts.ModuleKind.ESNext,target:ts.ScriptTarget.ES2020}}).outputText;
const {opcionesCuotas}=await import('data:text/javascript;base64,'+Buffer.from(jsCuotas).toString('base64'));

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

test('rechazo anterior deja de requerir atención y cuota en revisión no admite otro intento',()=>{
 const op={idVenta:1,idPlan:2,planActivo:true,saldoInicial:0,cuotas:[{idCuota:7,saldo:40}]};
 const v={idVoucher:1,idVenta:1,idPlan:2,idCuota:7,destino:'CUOTA',estadoVoucher:'RECHAZADO'};
 assert.equal(rechazosAccionables([v],[op]).length,1);
 assert.equal(rechazosAccionables([v,{...v,idVoucher:2,estadoVoucher:'PENDIENTE'}],[op]).length,0);
 assert.equal(rechazosAccionables([v,{...v,idVoucher:2}], [op])[0].idVoucher,2);
 assert.equal(destinoReintentoSeguro(v,[{...op,cuotas:[{idCuota:7,saldo:40,enRevision:true}]}]),undefined);
});

test('secuencia excluye pendientes, no permite saltar y abre siete días antes',()=>{const c=[{idCuota:4,numero:4,saldo:100,enRevision:true,fechaVencimiento:'2027-03-14'},{idCuota:5,numero:5,saldo:100,fechaVencimiento:'2027-04-14'},{idCuota:6,numero:6,saldo:100,fechaVencimiento:'2027-05-14'}];assert.equal(siguienteCuota(c).numero,5);assert.equal(modalidadCuota(c[1],'2027-04-06'),'ADELANTO');assert.equal(modalidadCuota(c[1],'2027-04-07'),'CUOTA');assert.equal(modalidadCuota(c[1],'2027-04-15'),'CUOTA');assert.equal(fechaDMY(c[1].fechaVencimiento),'14/04/2027');assert.equal(siguienteCuota([{...c[0],enRevision:false},...c.slice(1)]).numero,4);});

const comparacionJs=ts.transpileModule(readFileSync(new URL('../src/utils/compararCronogramas.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.ESNext,target:ts.ScriptTarget.ES2020}}).outputText;
const {compararPorVencimiento}=await import('data:text/javascript;base64,'+Buffer.from(comparacionJs).toString('base64'));
test('comparación conserva cuotas 7 a 12 y no muestra numeración interna de propuesta',()=>{
 const original=Array.from({length:6},(_,i)=>({numero:i+7,fecha:'2027-'+String(i+6).padStart(2,'0')+'-14',capital:2000,interes:197.9,importe:2197.9}));
 const nuevas=original.map((c,i)=>({...c,numero:i+1,importe:1443.74}));
 const reduce=compararPorVencimiento(original,nuevas,'REDUCIR_CUOTA');
 assert.deepEqual(reduce.map(f=>f.actual.numero),[7,8,9,10,11,12]);assert.equal(reduce[0].propuesta.importe,1443.74);
 const plazo=compararPorVencimiento(original,nuevas.slice(0,4),'REDUCIR_PLAZO');
 assert.deepEqual(plazo.filter(f=>!f.propuesta).map(f=>f.actual.numero),[11,12]);
 assert.ok(compararPorVencimiento(original,[],'LIQUIDACION_TOTAL').every(f=>!f.propuesta));
 assert.equal(compararPorVencimiento(original,nuevas.slice(1),'REDUCIR_PLAZO'),null);
 assert.equal(compararPorVencimiento(original,nuevas.slice(0,4),'REDUCIR_CUOTA'),null);
 assert.equal(compararPorVencimiento(original,[nuevas[0],nuevas[0]],'REDUCIR_PLAZO'),null);
});

const prepagoJS=ts.transpileModule(readFileSync(new URL('../src/utils/prepago.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.ESNext,target:ts.ScriptTarget.ES2020}}).outputText.replace('./compararCronogramas','data:text/javascript;base64,'+Buffer.from(comparacionJs).toString('base64'));
const {totalesLiquidacion,cuotasPendientesRevision,cuotasComparables}=await import('data:text/javascript;base64,'+Buffer.from(prepagoJS).toString('base64'));
test('liquidación suma capital e interés en céntimos, incluido devengo condonado',()=>{
 const cuotas=[{idCuota:7,numero:7,fechaVencimiento:'2027-06-14',capital:2091.14,interes:106.76,montoCuota:2197.90,saldoCuota:2197.90,estadoCalculado:'PENDIENTE'}];
 const r={idVenta:1,idPlan:2,moneda:'PEN',vinculante:false,modalidad:'LIQUIDACION_TOTAL',politicaLiquidacion:'SOLO_CAPITAL_V1',capitalAntes:2091.14,fechaCorte:'2027-05-20',interesFuturoOriginal:86.76,interesDevengado:0,interesDevengadoCondonado:20,ahorroTotalIntereses:106.76,montoReferencialDeposito:2091.14,cantidadCuotas:0,cuotas:[]};
 assert.deepEqual(totalesLiquidacion(cuotas,r),{actual:2197.9,capital:2091.14,interes:106.76});
 assert.ok(cuotasComparables({idVenta:1,financiamiento:{idPlanPago:2},cuotas},r));
 assert.equal(totalesLiquidacion(cuotas,{...r,montoReferencialDeposito:2111.14}),null);
 assert.deepEqual(cuotasPendientesRevision({cuotas:[{numero:5,enRevision:true}]},[{numero:5,enRevision:true},{numero:6,enRevision:true}]),[5,6]);
});

const estadoUrl='data:text/javascript;base64,'+Buffer.from(js).toString('base64');
const cronogramaJs=ts.transpileModule(readFileSync(new URL('../src/utils/cronogramaReal.ts',import.meta.url),'utf8'),{compilerOptions:{module:ts.ModuleKind.ESNext,target:ts.ScriptTarget.ES2020}}).outputText.replace('./estadoFinancieroPrepago',estadoUrl);
const {resumenCuotasConsolidado,coincideCuota}=await import('data:text/javascript;base64,'+Buffer.from(cronogramaJs).toString('base64'));
test('cierre distingue siete cuotas pagadas y cinco liquidadas sin imputaciones ficticias',()=>{
 const pagadas=Array.from({length:7},(_,i)=>({numero:i+1,estadoCalculado:'PAGADA',saldoCuota:0}));
 const sustituidas=Array.from({length:5},(_,i)=>({numero:i+8,estadoCalculado:'SUSTITUIDA',interes:35,saldoCuota:0,abonadoConfirmado:0}));
 const liquidadas=sustituidas.map(c=>({...c,estadoCalculado:'LIQUIDADA',interes:0}));
 const op={cuotas:[...pagadas,...sustituidas],financiamiento:{numeroCuotas:6,prepago:{cierreLiquidacion:{cuotas:[...pagadas,...liquidadas],aplicadoCuotas:14631.14,cuotasLiquidadas:5,liquidacionConfirmada:7041.71}}},movimientosConfirmados:[{tipo:'CUOTA',montoAplicado:13187.40},{tipo:'CUOTA',montoAplicado:1443.74},{tipo:'AMORTIZACION_CAPITAL',montoAplicado:7041.71}]};
 const r=resumenCuotasConsolidado(op);
 assert.equal(r.pagadas,7);assert.equal(r.cantidad,12);assert.equal(r.aplicado,14631.14);
 assert.equal(r.cuotas.filter(c=>coincideCuota(c,'LIQUIDADA','')).length,5);
 assert.ok(r.cuotas.slice(7).every(c=>c.interes===0&&c.abonadoConfirmado===0&&c.saldoCuota===0));
 assert.equal(op.cuotas[7].estadoCalculado,'SUSTITUIDA');
 const sinCierre=resumenCuotasConsolidado({...op,financiamiento:{numeroCuotas:6}});
 assert.equal(sinCierre.pagadas,7);assert.equal(sinCierre.cantidad,12);assert.equal(sinCierre.aplicado,14631.14);
 assert.equal(sinCierre.cuotas[7].estadoCalculado,'SUSTITUIDA');
});
