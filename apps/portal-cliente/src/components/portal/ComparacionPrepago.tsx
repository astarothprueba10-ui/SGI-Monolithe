import {Card} from '../ui/Card';
import {formatCurrency} from '../../utils/format';
import {fechaDMY} from '../../utils/secuenciaCuotas';
import {cuotasComparables} from '../../utils/prepago';
import {compararPorVencimiento} from '../../utils/compararCronogramas';
import type {PortalCronogramaOperacion} from '../../types/portal-cronograma';
import type {ProyeccionPrepago} from '../../types/portal-prepago';

export function ComparacionPrepago({operacion,r}:{operacion:PortalCronogramaOperacion;r:ProyeccionPrepago}) {
 const anteriores=cuotasComparables(operacion,r);
 const filas=anteriores&&compararPorVencimiento(anteriores.map(c=>({numero:c.numero,fecha:c.fechaVencimiento,capital:c.capital,interes:c.interes,importe:c.montoCuota})),r.cuotas.map(c=>({...c,fecha:c.vencimiento})),r.modalidad);
 if(!anteriores||!filas)return <p role="alert" className="rounded-field bg-warn-50 p-4 text-sm text-warn-700">El cronograma cambió o no coincide con la proyección. Actualiza la página y vuelve a simular.</p>;
 const total=r.modalidad==='LIQUIDACION_TOTAL',reduce=r.modalidad==='REDUCIR_CUOTA';
 const primera=filas.find(f=>f.propuesta);
 const ahorroCuota=primera&&Math.round((primera.actual.importe-primera.propuesta!.importe)*100)/100;
 const pagadas=operacion.cuotas.filter(c=>c.estadoCalculado==='PAGADA'&&c.saldoCuota===0);
 const valores=[[r.soloEstimacion?'Capital pendiente proyectado':'Capital pendiente actual',r.capitalAntes],['Abono a capital',r.capitalExtraordinario],['Capital restante',r.capitalDespues],
 ['Interés devengado',r.interesDevengado],[r.soloEstimacion?'Importe estimado':'Importe a pagar',r.montoReferencialDeposito],['Ahorro estimado en intereses',r.ahorroEstimado]] as const;
 return <div className="space-y-3">
 {r.soloEstimacion&&<div role="status" className="rounded-xl border border-sky-200 bg-sky-50 p-4 text-sm text-ink-800"><strong>Proyección condicional · no es una orden de pago</strong>{!!r.cuotasSupuestas?.length&&<p className="mt-1">Las cuotas {r.cuotasSupuestas.join(', ')} siguen en revisión. Esta propuesta supone que serán aprobadas; no modifica su estado ni las vuelve a cobrar.</p>}<p className="mt-1">Fecha de cálculo: {fechaDMY(r.fechaCorte)}. Si es futura, no corresponde a una liquidación al día de hoy.</p></div>}
 <p className="text-xs text-slateux-600">Estimación al {fechaDMY(r.fechaCorte)} · Cronograma V{r.version}. {r.advertencia}</p>
 {total?<Card className="overflow-hidden"><div className="bg-ink-800 p-5 text-white"><p className="text-xs font-semibold uppercase tracking-wide text-brass-400">Liquidación anticipada</p><h3 className="mt-1 text-xl font-bold">¡Termina de pagar tu lote!</h3><p className="mt-3 text-xs">{r.soloEstimacion?'Importe único proyectado':'Importe único de liquidación'}</p><p className="text-3xl font-bold tabular-nums">{formatCurrency(r.montoReferencialDeposito)}</p></div><div className="space-y-3 p-5 text-sm">
 <div className="flex justify-between gap-3"><span>Capital pendiente{r.soloEstimacion?' proyectado':''}</span><strong>{formatCurrency(r.capitalAntes)}</strong></div>
 <div className="flex justify-between gap-3"><span>Intereses futuros que ya no pagarías</span><strong className="text-success-700">{formatCurrency(r.interesFuturoOriginal)}</strong></div>
 {r.interesDevengadoCondonado!=null&&<div className="flex justify-between gap-3"><span>Interés devengado condonado</span><strong className="text-success-700">{formatCurrency(r.interesDevengadoCondonado)}</strong></div>}
 <div className="flex justify-between gap-3 border-t border-slateux-200 pt-3"><span className="font-semibold">Ahorro total de intereses</span><strong className="text-lg text-success-700">{formatCurrency(r.ahorroTotalIntereses??r.ahorroEstimado)}</strong></div>
 <p className="text-slateux-600">{anteriores.length} cuotas restantes → 0. Sin penalidad. {r.politicaLiquidacion==='SOLO_CAPITAL_V1'?'Solo se cobra el capital pendiente. ':''}Al aprobarse el pago, el financiamiento quedará liquidado y se conservará el historial.</p></div></Card>:<>
 <div className="grid gap-2 sm:grid-cols-2 lg:grid-cols-3">{valores.map(([t,n])=><Card key={t} className="p-3">
 <p className="text-xs text-slateux-600">{t}</p><p className={'mt-1 text-lg font-bold tabular-nums '+(t.startsWith('Ahorro')?'text-success-700':'text-ink-800')}>{formatCurrency(n)}</p></Card>)}</div>
 <div className="rounded-xl bg-ink-800 p-5 text-white">
 <p className="text-xs font-semibold uppercase tracking-wide text-brass-400">{total?'Resultado proyectado':'Tu próxima cuota proyectada'}</p>
 {primera?<><p className="mt-1 text-2xl font-bold tabular-nums">{formatCurrency(primera.propuesta!.importe)}</p><p className="mt-1 text-sm">Cuota {primera.actual.numero} · Vence {fechaDMY(primera.actual.fecha)}</p>
 {reduce&&ahorroCuota!=null&&ahorroCuota>0&&<p className="mt-2 text-sm">Reducción de {formatCurrency(ahorroCuota)} respecto a su importe actual.</p>}</>:<p className="mt-1 text-xl font-bold">Sin cuotas futuras si se confirma la liquidación</p>}
 <p className="mt-2 text-sm">Cuotas restantes: {anteriores.length} → {r.cantidadCuotas}. {total?'El historial de pagos se conserva.':reduce?'Se mantienen las fechas y las cuotas restantes.':'Se reducen las últimas obligaciones; la cuota final puede variar.'}</p></div>
 <Card as="section" className="p-4"><h3 className="font-semibold text-ink-800">Comparación de cuotas restantes</h3>
 <p className="mt-1 text-xs text-slateux-600">Se conserva la numeración de tu cronograma vigente. El abono a capital no equivale a cancelar mensualidades concretas.</p>
 <div className="mt-3 overflow-x-auto"><table className="w-full min-w-[620px] text-sm"><thead className="bg-slateux-50 text-xs text-slateux-600"><tr>
 {['Cuota','Vencimiento','Importe actual','Importe propuesto','Cambio'].map((t,i)=><th key={t} scope="col" className={'p-3 '+(i>=2&&i<=3?'text-right':'text-left')}>{t}</th>)}</tr></thead>
 <tbody className="divide-y divide-slateux-100">{filas.map(({actual,propuesta})=><tr key={actual.fecha}><td className="p-3 font-semibold">{actual.numero}</td><td className="p-3">{fechaDMY(actual.fecha)}</td><td className="p-3 text-right tabular-nums">{formatCurrency(actual.importe)}</td><td className="p-3 text-right font-semibold tabular-nums text-success-700">{propuesta?formatCurrency(propuesta.importe):'—'}</td><td className="p-3 text-xs">{propuesta?(Math.round(propuesta.importe*100)===Math.round(actual.importe*100)?'Sin cambio':'Recalculada'):total?'Se liquidaría':'Se eliminaría del plazo'}</td></tr>)}</tbody></table></div>
 <details className="mt-3 rounded-lg border border-slateux-200 p-3"><summary className="cursor-pointer text-sm font-semibold">Ver detalle de capital e intereses</summary><div className="mt-3 overflow-x-auto"><table className="w-full min-w-[620px] text-sm"><thead className="bg-slateux-50 text-xs"><tr>{['Cuota','Capital actual','Interés actual','Capital propuesto','Interés propuesto'].map(t=><th key={t} scope="col" className="p-2 text-left">{t}</th>)}</tr></thead><tbody className="divide-y divide-slateux-100">{filas.map(({actual,propuesta})=><tr key={actual.fecha}><td className="p-2">{actual.numero}</td><td className="p-2">{formatCurrency(actual.capital)}</td><td className="p-2">{formatCurrency(actual.interes)}</td><td className="p-2">{propuesta?formatCurrency(propuesta.capital):'—'}</td><td className="p-2">{propuesta?formatCurrency(propuesta.interes):'—'}</td></tr>)}</tbody></table></div></details>
 <p className="mt-3 text-sm font-medium text-ink-800">{pagadas.length?('Cuotas ya pagadas: '+pagadas.map(c=>c.numero).join(', ')+'. '):''}Tus pagos anteriores conservan sus importes y estados.</p>
 <p className="mt-1 text-xs text-slateux-600">Interés futuro desde el corte: {formatCurrency(r.interesFuturoOriginal)} → {formatCurrency(r.interesFuturoNuevo)}. El interés devengado se muestra por separado. La propuesta no sustituye el cronograma oficial.</p>
 </Card></>}</div>;
}
