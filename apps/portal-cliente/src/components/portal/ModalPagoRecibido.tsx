import {useEffect,useRef} from 'react';
import {CheckCircle2,ArrowRight} from 'lucide-react';
import {Button} from '../ui/Button';
import {formatCurrency,formatDate} from '../../utils/format';
import type {ResumenPagoRecibido} from '../../types/portal-vouchers';
export function ModalPagoRecibido({resumen:r,actualizando,onNuevo,onSalir}:{resumen:ResumenPagoRecibido;actualizando:boolean;onNuevo:()=>void;onSalir:()=>void}){
 const ref=useRef<HTMLDialogElement>(null);
 useEffect(()=>{const d=ref.current;d?.showModal();return()=>{if(d?.open)d.close();}},[]);
 return <dialog ref={ref} aria-labelledby="pago-recibido-titulo" onCancel={e=>{e.preventDefault();onSalir()}} className="w-[calc(100%-2rem)] max-w-lg rounded-2xl border-0 bg-white p-0 shadow-2xl backdrop:bg-ink-800/60">
 <div className="space-y-4 p-6"><div className="text-center"><CheckCircle2 className="mx-auto mb-3 h-12 w-12 text-success-700"/><h2 id="pago-recibido-titulo" className="text-xl font-bold text-ink-800">Registro recibido correctamente</h2><p className="mt-1 text-sm text-slateux-600">El registro fue enviado. Consulta su estado en el historial.</p></div>
 <div className="rounded-xl bg-brass-50 p-4 text-center"><p className="text-xs text-slateux-600">Importe registrado</p><p className="text-3xl font-bold tabular-nums text-ink-800">{formatCurrency(r.monto)}</p></div>
 <dl className="space-y-2 text-sm">{[['Concepto',r.concepto],['Compra',r.lote],['Medio de pago',r.medio],['Cuenta receptora',r.cuenta],['Fecha',formatDate(r.fecha)],['Estado',r.estado==='PENDIENTE'?'En revisión por Finanzas':r.estado==='APROBADO'?'Aprobado':'Rechazado']].map(([l,v])=><div key={l} className="flex justify-between gap-3 border-b border-slateux-100 pb-2"><dt className="text-slateux-600">{l}</dt><dd className="text-right font-semibold">{v}</dd></div>)}</dl>
 {r.ensayo&&<p className="rounded-lg bg-warn-50 p-2 text-xs text-warn-700">Operación de ensayo. No corresponde a una transferencia real.</p>}
 <p className="text-xs text-slateux-600">El saldo se actualizará después de que Finanzas confirme y aplique el ingreso.</p>
 <div className="flex flex-col-reverse gap-2 sm:flex-row sm:justify-end"><Button variant="secondary" onClick={onSalir}>Salir al historial</Button><Button disabled={actualizando} onClick={onNuevo} icon={<ArrowRight className="h-4 w-4"/>}>Realizar nuevo pago de cuota</Button></div></div></dialog>;
}
