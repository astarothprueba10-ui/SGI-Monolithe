import {avanceCapital} from '../../utils/estadoFinancieroPrepago';
import {ProgressBar} from '../ui/ProgressBar';
import {Card,CardHeader} from '../ui/Card';
import {formatCurrency} from '../../utils/format';
import type {ResumenPrepago} from '../../types/portal-prepago';
export function HistorialVersionesPortal({r}:{r:ResumenPrepago}) {
 const avance=avanceCapital(r);
 const valores=[['Capital contractual',r.capitalContractual],['Capital pendiente',r.capitalPendiente],['Capital extraordinario aplicado',r.capitalExtraordinarioConfirmado],
 ...(r.interesDevengadoConfirmado>0?[['Interés generado confirmado',r.interesDevengadoConfirmado] as const]:[]),['Ahorro de intereses',r.ahorroIntereses],['Pagos sin imputar',r.pagosConfirmadosSinAplicar]] as const;
 return <Card as="section"><CardHeader title="Evolución de tu financiamiento" description="Datos confirmados, no simulaciones."/>
 <div className="space-y-4 p-4"><div className="grid gap-2 sm:grid-cols-3">{valores.map(([t,n])=><div key={t} className="rounded-xl border border-slateux-200 p-3">
 <p className="text-xs text-slateux-600">{t}</p><p className="mt-1 font-semibold text-ink-800">{n==null?'Por conciliar':formatCurrency(n)}</p></div>)}</div>
 {avance!=null&&<div className="space-y-2"><p className="text-sm font-semibold">Capital amortizado: {avance.toFixed(1)}%</p><ProgressBar value={avance} label="Capital amortizado"/></div>}
 <h3 className="text-sm font-semibold">Historial de cronogramas</h3>
 {r.versiones.map(v=><div key={v.idPlan} className="flex flex-wrap justify-between gap-2 rounded-xl border border-slateux-200 p-3 text-sm">
 <div><p className="font-semibold">{v.version===1?'Cronograma inicial':'Cronograma actualizado'}</p><p className="text-xs text-slateux-600">Capital de apertura: {formatCurrency(v.capitalApertura)}</p>
 <p className="text-xs text-slateux-600">Intereses del plan: {formatCurrency(v.interesPlan)}</p></div>
 <span className="text-xs font-semibold">{v.vigente?'Vigente':v.estado==='SUSTITUIDO'?'Histórica · sustituida':v.estado}</span></div>)}
 <p className="text-xs text-slateux-600">Los planes históricos no constituyen nuevas obligaciones. El ahorro no es dinero devuelto.</p></div></Card>;
}
