import {liquidacionVersionada,saldoVersionado} from './estadoFinancieroPrepago';
import type {PortalCronogramaOperacion,PortalCuotaReal} from '../types/portal-cronograma';
import type {PortalFinanciamientoReal} from '../types/portal-resumen';
export type FiltroCronograma='TODAS'|'EN_REVISION'|'PENDIENTE'|'PAGADA'|'LIQUIDADA'|'ATRASADAS'|'VENCIDA'|'PROXIMAS'|'INICIAL';
const cents=(n:number)=>Math.round(n*100);
export function inicialConciliada(p:PortalFinanciamientoReal):number{
 return Math.max(0,cents(p.inicialAdicionalPactada)-cents(p.saldoInicial))/100;
}
export function coincideCuota(c:PortalCuotaReal,filtro:FiltroCronograma,busqueda:string):boolean{
 const q=busqueda.trim().toLowerCase();
 const estado=filtro==='TODAS'||(filtro==='EN_REVISION'?!!c.enRevision:filtro==='PENDIENTE'?!c.enRevision&&((c.estadoCalculado==='PENDIENTE'||(c.estadoCalculado==='PARCIAL'&&!c.cuotaAtrasada))):filtro==='ATRASADAS'?c.cuotaAtrasada:filtro==='PROXIMAS'?c.proxima7Dias:filtro==='INICIAL'?false:c.estadoCalculado===filtro);
 return estado&&(!q||('cuota '+c.numero).includes(q)||String(c.numero)===q||c.fechaVencimiento.includes(q));
}
export function resumenPago(o:PortalCronogramaOperacion):{total:number;conciliado:number;saldo:number;liquidado:boolean}|null{
 const formalizada=['CONFIRMADA','CONTRATADA','COMPLETADA'].includes(o.estadoVenta??'');
 if(o.estadoVenta==='ANULADA')return null;
 if(o.modalidad==='CONTADO'){
  if(o.precioVenta==null||o.montoContadoAcreditado==null||o.precioVenta<=0)return null;
  const total=cents(o.precioVenta),conciliado=cents(o.montoContadoAcreditado),saldo=Math.max(0,total-conciliado);
  return {total:total/100,conciliado:conciliado/100,saldo:saldo/100,liquidado:formalizada&&o.pagoContadoCompleto===true&&saldo===0};
 }
 const p=o.financiamiento;
 if(!p||o.reservaConfirmada==null)return null;
 if(p.prepago){
  const r=p.prepago;
  if(r.idPlan!==p.idPlanPago)return null;
  const conciliado=cents(o.reservaConfirmada)+o.movimientosConfirmados.reduce((s,m)=>s+cents(m.montoAplicado),0);
  const saldo=cents(saldoVersionado(r));
  const cuotasSinSaldo=o.cuotas.every(c=>['PAGADA','SUSTITUIDA'].includes(c.estadoCalculado)&&cents(c.saldoCuota)===0);
  return {total:(conciliado+saldo)/100,conciliado:conciliado/100,saldo:saldo/100,
    liquidado:formalizada&&o.estadoPlan==='COMPLETADO'&&liquidacionVersionada(r)&&cuotasSinSaldo&&
    cents(o.reservaConfirmada)===cents(p.reservaAcreditada)&&conciliado>0};
 }
 const total=cents(p.totalCuotasPactado)+cents(p.inicialAdicionalPactada)+cents(p.reservaAcreditada);
 const conciliado=cents(p.totalAplicadoCuotas)+cents(inicialConciliada(p))+cents(o.reservaConfirmada);
 const saldo=Math.max(0,total-conciliado);
 const cuotas=o.cuotas;
 const pagadas=cuotas.length===p.numeroCuotas&&cuotas.every(c=>c.estadoCalculado==='PAGADA'&&cents(c.saldoCuota)===0);
 return {total:total/100,conciliado:conciliado/100,saldo:saldo/100,liquidado:formalizada&&total>0&&saldo===0&&cents(p.saldoTotal)===0&&cents(p.saldoInicial)===0&&cents(p.saldoCuotas)===0&&pagadas};
}

/** Los importes proceden exclusivamente de aplicaciones confirmadas y de la proyección de cierre del servidor. */
export function resumenCuotasConsolidado(o:PortalCronogramaOperacion){
 const cierre=o.financiamiento?.prepago?.cierreLiquidacion;
 const cuotas=cierre?.cuotas??o.cuotas;
 const aplicado=o.movimientosConfirmados.filter(m=>m.tipo==='CUOTA').reduce((s,m)=>s+cents(m.montoAplicado),0)/100;
 return {cuotas,cantidad:cuotas.length,pagadas:cuotas.filter(c=>c.estadoCalculado==='PAGADA').length,
  aplicado:cierre?.aplicadoCuotas??aplicado,cierre};
}
