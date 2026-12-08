import {useState} from 'react';
import {Eye,X} from 'lucide-react';
import {avanceCapital} from '../../utils/estadoFinancieroPrepago';
import {ProgressBar} from '../ui/ProgressBar';
import {Card,CardHeader} from '../ui/Card';
import {formatCurrency} from '../../utils/format';
import type {ResumenPrepago} from '../../types/portal-prepago';
export function HistorialVersionesPortal({r}:{r:ResumenPrepago}) {
 const avance=avanceCapital(r);
 const [abierto,setAbierto]=useState<number|null>(null);
 const fecha=(s:string)=>s.slice(0,10).split('-').reverse().join('/');
 const valores=[['Capital contractual',r.capitalContractual],['Capital pendiente',r.capitalPendiente],['Capital extraordinario aplicado',r.capitalExtraordinarioConfirmado],
 ...(r.interesDevengadoConfirmado>0?[['Interés generado confirmado',r.interesDevengadoConfirmado] as const]:[]),['Ahorro de intereses',r.ahorroIntereses],['Pagos sin imputar',r.pagosConfirmadosSinAplicar]] as const;
 return <Card as="section"><CardHeader title="Evolución de tu financiamiento" description="Datos confirmados, no simulaciones."/>
 <div className="space-y-4 p-4"><div className="grid gap-2 sm:grid-cols-3">{valores.map(([t,n])=><div key={t} className="rounded-xl border border-slateux-200 p-3">
 <p className="text-xs text-slateux-600">{t}</p><p className="mt-1 font-semibold text-ink-800">{n==null?'Por conciliar':formatCurrency(n)}</p></div>)}</div>
 {avance!=null&&<div className="space-y-2"><p className="text-sm font-semibold">Capital amortizado: {avance.toFixed(1)}%</p><ProgressBar value={avance} label="Capital amortizado"/></div>}
 <h3 className="text-sm font-semibold">Historial de cronogramas</h3>
 {r.versiones.map(v=><div key={v.idPlan} className="overflow-hidden rounded-xl border border-slateux-200 text-sm"><div className="flex flex-wrap items-center justify-between gap-3 p-4">
 <div className="min-w-0 flex-1"><p className="font-semibold">{v.version===1?'Cronograma inicial':v.fechaAplicacion?'Cronograma aplicado desde '+fecha(v.fechaAplicacion):'Cronograma histórico'}</p><p className="mt-1 text-xs text-slateux-600">Capital de apertura: {formatCurrency(v.capitalApertura)} · Intereses: {formatCurrency(v.interesPlan)}</p></div>
 <span className={'rounded-full px-2.5 py-1 text-xs font-semibold '+(v.vigente?'bg-success-50 text-success-700':'bg-slateux-100 text-slateux-600')}>{v.vigente?'Vigente':v.estado==='SUSTITUIDO'?'Histórico · sustituido':v.estado}</span>
 <button type="button" onClick={()=>setAbierto(x=>x===v.idPlan?null:v.idPlan)} aria-expanded={abierto===v.idPlan} aria-label={abierto===v.idPlan?'Cerrar cronograma':'Ver cronograma'} title={abierto===v.idPlan?'Cerrar cronograma':'Ver cronograma'} className="rounded-md border border-slateux-200 p-2 hover:bg-slateux-50">{abierto===v.idPlan?<X className="h-4 w-4"/>:<Eye className="h-4 w-4"/>}</button></div>
 {abierto===v.idPlan&&<div className="border-t border-slateux-200 bg-slateux-50 p-4"><p className="mb-3 text-xs text-slateux-600">{v.vigente?'Cronograma vigente.':'Importes originales de este cronograma; las cuotas sustituidas no son exigibles ni equivalen a pagos.'}</p>{v.cuotas?.length?<div className="overflow-x-auto rounded-lg border border-slateux-200 bg-white"><table className="w-full min-w-[680px] text-left text-xs"><thead className="bg-slateux-50"><tr>{['Cuota','Vencimiento','Capital','Interés','Importe','Pagado','Estado'].map(t=><th key={t} className="px-3 py-2">{t}</th>)}</tr></thead><tbody>{v.cuotas.map(q=><tr key={q.numero} className="border-t border-slateux-100"><td className="p-3">{q.numero}</td><td className="p-3 whitespace-nowrap">{fecha(q.vencimiento)}</td><td className="p-3 whitespace-nowrap">{formatCurrency(q.capital)}</td><td className="p-3 whitespace-nowrap">{formatCurrency(q.interes)}</td><td className="p-3 whitespace-nowrap font-semibold">{formatCurrency(q.importe)}</td><td className="p-3 whitespace-nowrap">{formatCurrency(q.abonadoConfirmado)}</td><td className="p-3">{q.estadoRegistrado==='SUSTITUIDA'?'Sustituida':q.estadoRegistrado==='PAGADA'?'Pagada':q.estadoRegistrado==='PENDIENTE'?'Pendiente':q.estadoRegistrado}</td></tr>)}</tbody><tfoot><tr className="border-t border-slateux-200 font-semibold"><td colSpan={2} className="p-3">Total</td><td className="p-3">{formatCurrency(v.cuotas.reduce((n,q)=>n+q.capital,0))}</td><td className="p-3">{formatCurrency(v.cuotas.reduce((n,q)=>n+q.interes,0))}</td><td className="p-3">{formatCurrency(v.cuotas.reduce((n,q)=>n+q.importe,0))}</td><td className="p-3">{formatCurrency(v.cuotas.reduce((n,q)=>n+q.abonadoConfirmado,0))}</td><td/></tr></tfoot></table></div>:<p className="text-xs">No hay cuotas registradas en este cronograma.</p>}</div>}</div>)}
 <p className="text-xs text-slateux-600">Los planes históricos no constituyen nuevas obligaciones. El ahorro no es dinero devuelto.</p></div></Card>;
}
