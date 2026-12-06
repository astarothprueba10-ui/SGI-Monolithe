import type {PortalOperacionReal} from '../types/portal-resumen';

type Indicador={id:'lotes'|'contado'|'financiamiento'|'deuda'|'cuotas';label:string;value:number};

/** El resumen del servidor es la fuente de verdad; no incluye deuda estimada de planes pendientes. */
export function indicadoresInicio(operaciones:PortalOperacionReal[]):Indicador[]{
 const adquiridas=operaciones.filter(o=>['CONFIRMADA','CONTRATADA','COMPLETADA'].includes(o.estado_venta));
 const planes=adquiridas.flatMap(o=>o.modalidad!=='CONTADO'&&o.financiamiento?[o.financiamiento]:[]);
 const lotes=new Set(adquiridas.map(o=>o.id_venta)).size;
 const contado=adquiridas.filter(o=>o.modalidad==='CONTADO'&&o.pago_contado_completo===true).length;
 const deuda=planes.reduce((total,p)=>total+Math.round(Math.max(0,p.saldoTotal)*100),0)/100;
 const cuotas=planes.reduce((total,p)=>total+Math.max(0,p.numeroCuotas-p.cuotasPagadas),0);
 const items:Indicador[]=[
  {id:'lotes',label:'Lotes adquiridos',value:lotes},
  {id:'contado',label:'Contado acreditado',value:contado},
  {id:'financiamiento',label:'Financiamiento vigente',value:planes.length},
  {id:'deuda',label:'Deuda actual',value:deuda},
  {id:'cuotas',label:'Cuotas restantes',value:cuotas}
 ];
 return items.filter(k=>Number.isFinite(k.value)&&k.value>0);
}
