import {saldoVersionado} from './estadoFinancieroPrepago';
import type {PortalOperacionReal} from '../types/portal-resumen';

type Indicador={id:'lotes'|'contado'|'financiamiento'|'deuda'|'cuotas';label:string;value:number;detalle?:string};

/** El resumen del servidor es la fuente de verdad; no incluye deuda estimada de planes pendientes. */
export function indicadoresInicio(operaciones:PortalOperacionReal[]):Indicador[]{
 const vinculadas=[...new Map(operaciones.filter(o=>['PENDIENTE','CONFIRMADA','CONTRATADA','COMPLETADA'].includes(o.estado_venta)).map(o=>[o.id_venta,o])).values()];
 const adquiridas=vinculadas.filter(o=>['CONFIRMADA','CONTRATADA','COMPLETADA'].includes(o.estado_venta));
 const planes=adquiridas.flatMap(o=>o.modalidad!=='CONTADO'&&o.financiamiento?[o.financiamiento]:[]);
 const lotes=vinculadas.length;
 const pendientes=vinculadas.length-adquiridas.length;
 const detalleLotes=pendientes>0?`${adquiridas.length} formalizad${adquiridas.length===1?'o':'os'} · ${pendientes} pendiente${pendientes===1?'':'s'}`:undefined;
 const contado=adquiridas.filter(o=>o.modalidad==='CONTADO'&&o.pago_contado_completo===true).length;
 const deuda=planes.reduce((total,p)=>total+Math.round(Math.max(0,p.prepago?saldoVersionado(p.prepago):p.saldoTotal)*100),0)/100;
 const deudaCerrada=adquiridas.filter(o=>!o.financiamiento&&o.prepago).reduce((s,o)=>s+Math.round(saldoVersionado(o.prepago!)*100),0)/100;
 const cuotas=planes.reduce((total,p)=>total+Math.max(0,p.numeroCuotas-p.cuotasPagadas),0);
 const items:Indicador[]=[
  {id:'lotes',label:'Lotes adquiridos',value:lotes,detalle:detalleLotes},
  {id:'contado',label:'Contado acreditado',value:contado},
  {id:'financiamiento',label:'Financiamiento vigente',value:planes.length},
  {id:'deuda',label:'Deuda actual',value:deuda+deudaCerrada},
  {id:'cuotas',label:'Cuotas restantes',value:cuotas}
 ];
 return items.filter(k=>Number.isFinite(k.value)&&k.value>0);
}
