import {compararPorVencimiento} from './compararCronogramas';
import type {ModalidadPrepago,EstadoAtencion,AtencionPrepago,ProyeccionPrepago} from '../types/portal-prepago';
import type {PortalCronogramaOperacion} from '../types/portal-cronograma';
export const modalidades:Record<ModalidadPrepago,string>={
 REDUCIR_PLAZO:'Reducir plazo',REDUCIR_CUOTA:'Reducir cuota mensual',LIQUIDACION_TOTAL:'Liquidar financiamiento'
};
export const estadosAtencion:Record<EstadoAtencion,string>={
 RECIBIDA:'Recibida',EN_REVISION:'En revisión',REQUIERE_INFORMACION:'Requiere información',ATENDIDA:'Atendida',CANCELADA:'Cancelada'
};
export function abonoValido(modo:ModalidadPrepago,monto:string):boolean {
 return modo==='LIQUIDACION_TOTAL'||(/^\d{1,12}(\.\d{1,2})?$/.test(monto.trim())&&Number(monto)>0);
}
export function montoSolicitud(modo:ModalidadPrepago,monto:string):number|null {
 return modo==='LIQUIDACION_TOTAL'?null:Number(monto);
}
export function atencionAbierta(a:AtencionPrepago):boolean {
 return ['RECIBIDA','EN_REVISION','REQUIERE_INFORMACION'].includes(a.estado);
}
export function puedeSolicitar(o:PortalCronogramaOperacion):boolean {
 return o.modalidad==='FINANCIADA'&&o.estadoPlan==='ACTIVO'&&
 ['CONTRATADA','CONFIRMADA'].includes(o.estadoVenta??'')&&!!o.financiamiento;
}
const cents=(n:number)=>Math.round(n*100);
export function cuotasComparables(o:PortalCronogramaOperacion,r:ProyeccionPrepago) {
 const p=o.financiamiento;
 if(!p||o.idVenta!==r.idVenta||p.idPlanPago!==r.idPlan||r.moneda!=='PEN'||r.vinculante!==false)return null;
 const supuestas=new Set(r.soloEstimacion?r.cuotasSupuestas??[]:[]);
 const cuotas=o.cuotas.filter(c=>!supuestas.has(c.numero)&&c.saldoCuota>0&&c.estadoCalculado!=='SUSTITUIDA'&&c.estadoCalculado!=='ANULADA');
 if(!cuotas.length||cuotas.some(c=>cents(c.saldoCuota)!==cents(c.montoCuota)||c.fechaVencimiento<=r.fechaCorte))return null;
 const capital=cuotas.reduce((s,c)=>s+cents(c.capital),0),interes=cuotas.reduce((s,c)=>s+cents(c.interes),0);
 if(capital!==cents(r.capitalAntes)||interes!==cents(r.interesFuturoOriginal)+cents(r.interesDevengado)+cents(r.interesDevengadoCondonado??0))return null;
 if(r.cantidadCuotas!==r.cuotas.length||!compararPorVencimiento(cuotas.map(c=>({numero:c.numero,fecha:c.fechaVencimiento,capital:c.capital,interes:c.interes,importe:c.montoCuota})),r.cuotas.map(c=>({...c,fecha:c.vencimiento})),r.modalidad))return null;
 return cuotas;
}

/** Totales monetarios exactos; nunca presentar como solo capital una cotización que no lo respete. */
export function totalesLiquidacion(cuotas:{capital:number;interes:number;montoCuota:number}[],r:ProyeccionPrepago) {
 if(r.modalidad!=='LIQUIDACION_TOTAL'||r.politicaLiquidacion!=='SOLO_CAPITAL_V1')return null;
 const capital=cuotas.reduce((s,c)=>s+cents(c.capital),0),interes=cuotas.reduce((s,c)=>s+cents(c.interes),0),actual=cuotas.reduce((s,c)=>s+cents(c.montoCuota),0);
 if(actual!==capital+interes||capital!==cents(r.montoReferencialDeposito)||interes!==cents(r.ahorroTotalIntereses??-1)||cents(r.interesDevengado)!==0)return null;
 return {capital:capital/100,interes:interes/100,actual:actual/100};
}
export function cuotasPendientesRevision(o:PortalCronogramaOperacion,cuotasPago:{numero:number;enRevision?:boolean}[]) {
 return [...new Set([...o.cuotas.filter(c=>c.enRevision).map(c=>c.numero),...cuotasPago.filter(c=>c.enRevision).map(c=>c.numero)])].sort((a,b)=>a-b);
}
