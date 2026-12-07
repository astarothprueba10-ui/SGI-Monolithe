import {Card} from '../ui/Card';
import {formatCurrency,formatDate} from '../../utils/format';
import {cuotasComparables} from '../../utils/prepago';
import type {PortalCronogramaOperacion} from '../../types/portal-cronograma';
import type {ProyeccionPrepago} from '../../types/portal-prepago';

function Tabla({titulo,cuotas}:{titulo:string;cuotas:{numero:number;fecha:string;capital:number;interes:number;importe:number}[]}) {
 return <Card as="section" className="p-4"><h3 className="font-semibold text-ink-800">{titulo}</h3>
 {!cuotas.length?<p className="mt-3 text-sm text-slateux-600">Sin cuotas futuras.</p>:<div className="mt-3 overflow-x-auto">
 <table className="w-full min-w-[480px] text-sm"><thead className="bg-slateux-50 text-xs text-slateux-600"><tr>
 {['Cuota','Vencimiento','Capital','Interés','Importe'].map(t=><th key={t} scope="col" className="p-2 text-left">{t}</th>)}</tr></thead>
 <tbody className="divide-y divide-slateux-100">{cuotas.map(c=><tr key={c.numero}><td className="p-2">{c.numero}</td><td className="p-2">{formatDate(c.fecha)}</td>
 <td className="p-2">{formatCurrency(c.capital)}</td><td className="p-2">{formatCurrency(c.interes)}</td><td className="p-2 font-semibold">{formatCurrency(c.importe)}</td></tr>)}</tbody></table></div>}</Card>;
}
export function ComparacionPrepago({operacion,r}:{operacion:PortalCronogramaOperacion;r:ProyeccionPrepago}) {
 const anteriores=cuotasComparables(operacion,r);
 if(!anteriores)return <p role="alert" className="rounded-field bg-warn-50 p-4 text-sm text-warn-700">El cronograma cambió o no coincide con la proyección. Actualiza la página y vuelve a simular.</p>;
 const valores=[[r.soloEstimacion?'Capital pendiente proyectado':'Capital pendiente actual',r.capitalAntes],['Abono a capital',r.capitalExtraordinario],['Capital restante',r.capitalDespues],
 ['Interés devengado',r.interesDevengado],[r.soloEstimacion?'Importe estimado':'Importe a pagar',r.montoReferencialDeposito],['Ahorro estimado',r.ahorroEstimado]] as const;
 return <div className="space-y-3">
 {r.soloEstimacion&&<div role="status" className="rounded-xl border border-sky-200 bg-sky-50 p-4 text-sm text-ink-800"><strong>Proyección condicional · no es una orden de pago</strong>{!!r.cuotasSupuestas?.length&&<p className="mt-1">Supone que Finanzas aprueba las cuotas {r.cuotasSupuestas.join(', ')} ya presentadas. No vuelve a cobrar esas cuotas.</p>}<p className="mt-1">Fecha de cálculo: {formatDate(r.fechaCorte)}. Si es futura, no corresponde a una liquidación al día de hoy.</p></div>}
 <p className="text-xs text-slateux-600">Estimación al {formatDate(r.fechaCorte)} · Cronograma V{r.version}. {r.advertencia}</p>
 <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">{valores.map(([t,n])=><Card key={t} className="p-3">
 <p className="text-xs text-slateux-600">{t}</p><p className={'mt-1 text-lg font-bold tabular-nums '+(t==='Ahorro estimado'?'text-success-700':'text-ink-800')}>{formatCurrency(n)}</p></Card>)}</div>
 <div className="rounded-xl border border-slateux-200 bg-slateux-50 p-4 text-sm">
 <p>Cuotas pendientes: <strong>{anteriores.length} → {r.cantidadCuotas}</strong></p>
 <p className="mt-2">Cuota de referencia: <strong>{formatCurrency(anteriores[0].montoCuota)} → {formatCurrency(r.cuotaReferencia)}</strong></p>
 <p className="mt-2">Interés futuro desde el corte: <strong>{formatCurrency(r.interesFuturoOriginal)} → {formatCurrency(r.interesFuturoNuevo)}</strong></p>
 <p className="mt-2 text-xs text-slateux-600">La cuota final puede variar. El devengo del período en curso se muestra por separado. La propuesta no sustituye el cronograma oficial.</p></div>
 <details className="rounded-xl border border-slateux-200 p-3"><summary className="cursor-pointer text-sm font-semibold">Ver cronograma actual</summary><Tabla titulo="Cronograma pendiente actual" cuotas={anteriores.map(c=>({numero:c.numero,fecha:c.fechaVencimiento,capital:c.capital,interes:c.interes,importe:c.montoCuota}))}/></details>
 <Tabla titulo="Así quedaría tu cronograma" cuotas={r.cuotas.map(c=>({...c,fecha:c.vencimiento}))}/>
 </div>;
}
