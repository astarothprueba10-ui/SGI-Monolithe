import type {CierreLiquidacion,ModalidadPrepago} from '../types/prepago';
const cents=(n:number)=>Math.round(n*100);
export function etiquetaExtraordinaria(m:ModalidadPrepago){
 return m==='REDUCIR_CUOTA'?'Amortización · reducir cuota':m==='REDUCIR_PLAZO'?'Amortización · reducir plazo':'Liquidación anticipada';
}
/** Conciliación de dos lecturas del mismo dinero: obligaciones cubiertas e ingresos reales. */
export function conciliarCierre(c:CierreLiquidacion){
 const operaciones=c.operacionesExtraordinarias??[];
 const amortizaciones=operaciones.filter(o=>o.modalidad!=='LIQUIDACION_TOTAL');
 const liquidaciones=operaciones.filter(o=>o.modalidad==='LIQUIDACION_TOTAL');
 const suma=(xs:number[])=>xs.reduce((a,b)=>a+cents(b),0);
 const capital=suma(c.cuotas.map(q=>q.capital))+suma(amortizaciones.map(o=>o.capital));
 const intereses=suma(c.cuotas.map(q=>q.interes))+suma(amortizaciones.map(o=>o.interes));
 const total=capital+intereses;
 const ordinarias=c.cuotas.filter(q=>q.estadoCalculado==='PAGADA');
 const liquidadas=c.cuotas.filter(q=>q.estadoCalculado==='LIQUIDADA');
 const valido= c.trazabilidadCompleta===true && c.capitalOriginal!=null && c.cuotas.length===c.cantidadCuotas
  && new Set(c.cuotas.map(q=>q.numero)).size===c.cantidadCuotas
  && ordinarias.length===c.cuotasPagadas&&liquidadas.length===c.cuotasLiquidadas
  && c.cuotas.every(q=>q.saldoCuota===0&&cents(q.montoCuota)===cents(q.capital)+cents(q.interes))
  && ordinarias.every(q=>cents(q.abonadoConfirmado)===cents(q.montoCuota))
  && liquidadas.every(q=>q.interes===0&&q.abonadoConfirmado===0)
  && liquidaciones.length===1&&liquidaciones[0].codigoPago===c.codigoPagoLiquidacion
  && liquidaciones[0].interes===0&&cents(liquidaciones[0].importe)===cents(c.liquidacionConfirmada)
  && suma(liquidadas.map(q=>q.capital))===cents(c.liquidacionConfirmada)
  && suma(ordinarias.map(q=>q.abonadoConfirmado))===cents(c.aplicadoCuotas)
  && suma(amortizaciones.map(o=>o.capital))===cents(c.amortizacionConfirmada)
  && operaciones.every(o=>cents(o.importe)===cents(o.capital)+cents(o.interes))
  && new Set(operaciones.map(o=>o.codigoPago)).size===operaciones.length
  && capital===cents(c.capitalOriginal)&&intereses===cents(c.interesesPagados)
  && total===cents(c.totalFinanciamiento)
  && cents(c.aplicadoCuotas)+suma(operaciones.map(o=>o.importe))===total;
 return {valida:valido,operaciones,amortizaciones,capital:capital/100,intereses:intereses/100,total:total/100};
}
