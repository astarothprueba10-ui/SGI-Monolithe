import { AlertTriangle, Wallet } from 'lucide-react';
import type { CrmSaldoVenta, CrmCronogramaVenta } from '../../services/crmBackend';
import { SimuladorPrepago } from '../financing/SimuladorPrepago';

const soles=(n:number|undefined|null)=>n==null?'Por verificar':'S/ '+n.toLocaleString('es-PE',{minimumFractionDigits:2,maximumFractionDigits:2});
const mensajes: Record<string,string> = {
  DIFERENCIA_CRONOGRAMA_HISTORICO:'Existe una diferencia entre el total contractual y la suma de cuotas históricas. Requiere revisión.',
  INICIAL_SIN_APLICACIONES_CONFIRMADAS_COMPLETAS:'La inicial aún requiere conciliación.',
  PAGO_CONFIRMADO_SIN_IMPUTAR:'Existen pagos confirmados aún sin imputación.',
  CUOTAS_INCOMPLETAS:'El número de cuotas registradas no coincide con el plazo pactado.',
  CUOTAS_ANTES_DE_FIRMA:'Hay cuotas registradas en un plan pendiente de firma.'
};
function Indicador({titulo,valor,detalle,verde=false}:{titulo:string;valor:string;detalle?:string;verde?:boolean}){
 return <div className={'min-w-0 rounded-xl border border-brand-100 p-3 shadow-sm '+(verde?'bg-emerald-50/60':'bg-brand-50/50')}>
  <dt className="text-[11px] font-medium text-brand-600">{titulo}</dt>
  <dd className={'mt-1 text-lg font-bold tabular-nums '+(verde?'text-emerald-800':'text-brand-900')}>{valor}</dd>
  {detalle&&<p className="mt-1 text-[11px] text-brand-500">{detalle}</p>}
 </div>;
}
/** Una sola lectura financiera por venta; no mezcla obligaciones de otras compras del titular. */
export function SaldoFinancieroVentaPanel({saldo,cronograma,idVenta}:{saldo:CrmSaldoVenta;cronograma:CrmCronogramaVenta;idVenta:number}){
 if(saldo.tipoSaldo!=='FINANCIADA')return null;
 const cierre=cronograma.prepago?.cierreLiquidacion??saldo.prepago?.cierreLiquidacion;
 const plazo=cierre?.plazoOriginal??saldo.prepago?.plazoOriginal??(saldo.numeroVersion===1||saldo.numeroVersion==null?saldo.numeroCuotasPactadas:null);
 const inicial=cierre?.inicialConfirmada??saldo.inicialAbonadaConfirmada;
 const reserva=cierre?.reservaConfirmada??saldo.prepago?.reservaConfirmada??saldo.reservaAplicada;
 const proyeccion=saldo.estadoPlan==='PENDIENTE';
 const saldoActual=cierre?0:saldo.saldoFinanciamiento;
 const alertas=saldo.alertasConciliacion??[];
 return <section className="mt-4 space-y-4" aria-label="Plan y saldo del financiamiento">
  <div className="flex flex-wrap items-center justify-between gap-2">
    <h4 className="flex items-center gap-2 text-sm font-bold text-brand-900"><Wallet className="h-4 w-4"/>Plan de financiamiento</h4>
    {cierre&&<span className="rounded-full bg-emerald-50 px-3 py-1 text-xs font-semibold text-emerald-800">Financiamiento liquidado</span>}
  </div>
  <dl className="grid grid-cols-1 gap-3 sm:grid-cols-3">
    <Indicador titulo="Plazo original de financiamiento" valor={plazo==null?'Por verificar':plazo+' '+(plazo===1?'mes':'meses')}/>
    <Indicador titulo="Capital originalmente financiado" valor={soles(cierre?.capitalOriginal??saldo.capitalFinanciado)}/>
    <Indicador titulo={cierre?'Intereses efectivamente pagados':'Intereses del cronograma actual'} valor={soles(cierre?.interesesPagados??saldo.interesTotal)}/>
  </dl>
  <h4 className="text-sm font-bold text-brand-900">Saldo del financiamiento</h4>
  {cierre?<dl className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
    <Indicador titulo="Total definitivo del financiamiento" valor={soles(cierre.totalFinanciamiento)} detalle="Sin incluir inicial ni reserva"/>
    <Indicador titulo="Aplicado a cuotas" valor={soles(cierre.aplicadoCuotas)} detalle="Pagos ordinarios confirmados de todo el financiamiento" verde/>
    <Indicador titulo="Saldo de cuotas" valor={soles(0)} detalle="Importe pendiente del financiamiento" verde/>
    <Indicador titulo="Inicial conciliada" valor={soles(inicial)} verde/>
    <Indicador titulo="Cuotas pagadas" valor={cierre.cuotasPagadas+' de '+cierre.cantidadCuotas} detalle={cierre.cuotasLiquidadas+' cuotas liquidadas'} verde/>
    <Indicador titulo="Reserva acreditada" valor={soles(reserva)} detalle="Aplicada al precio de venta"/>
    <Indicador titulo="Amortización anticipada" valor={soles(cierre.amortizacionConfirmada)} detalle="Abonos extraordinarios anteriores a capital" verde/>
    <Indicador titulo="Liquidación anticipada" valor={soles(cierre.liquidacionConfirmada)} detalle="Capital extinguido en un único pago" verde/>
    <Indicador titulo="Ahorro total en intereses" valor={soles(cierre.ahorroIntereses)} detalle="Intereses que no se cobraron" verde/>
  </dl>:<><p className="text-xs text-brand-600">{proyeccion?'Plan proyectado, pendiente de formalización. No constituye deuda exigible.':'Importes del cronograma registrado y sus aplicaciones confirmadas.'}</p>
  <dl className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
    <Indicador titulo="Total del cronograma actual" valor={soles(saldo.totalPlanCuotas)}/>
    <Indicador titulo="Aplicado a cuotas del plan actual" valor={soles(saldo.abonadoCuotasConfirmado)}/>
    <Indicador titulo={proyeccion?'Financiamiento proyectado':'Saldo de cuotas'} valor={soles(saldoActual)} verde={saldoActual===0}/>
    <Indicador titulo="Inicial conciliada" valor={soles(inicial)} detalle={(saldo.inicialSinAplicacionConfirmada??0)>0?'Por conciliar: '+soles(saldo.inicialSinAplicacionConfirmada):undefined}/>
    <Indicador titulo="Reserva acreditada" valor={soles(reserva)}/>
    <Indicador titulo="Cuotas pagadas del plan actual" valor={(cronograma.cuotasPagadas??0)+' de '+(cronograma.numeroCuotas??0)}/>
  </dl></>}
  {cierre?.totalPropiedad!=null&&<div className="flex flex-wrap items-center justify-between gap-2 rounded-lg border border-emerald-100 bg-emerald-50 p-3 text-sm font-semibold text-emerald-900"><span>Total pagado por la propiedad (incluye inicial y reserva)</span><span className="tabular-nums">{soles(cierre.totalPropiedad)}</span></div>}
  {(saldo.pagosConfirmadosSinAplicar??0)>0&&<p className="text-xs text-amber-800">Pagos confirmados sin imputar: {soles(saldo.pagosConfirmadosSinAplicar)}.</p>}
  {alertas.length>0&&<div className="space-y-1 rounded-lg border border-amber-200 bg-amber-50 p-3">
    <p className="flex items-center gap-1 text-xs font-bold text-amber-900"><AlertTriangle className="h-4 w-4"/>Revisión contable requerida</p>
    {alertas.map(code=><p key={code} className="text-xs text-amber-800">{mensajes[code]??code}</p>)}
  </div>}
  {!cierre&&saldo.estadoPlan==='ACTIVO'&&saldo.cuotasExigibles&&saldoActual!=null&&saldoActual>0&&<SimuladorPrepago idVenta={idVenta}/>}
 </section>;
}
