import {useEffect,useState,type FormEvent} from 'react';
import {Card} from '../ui/Card';
import {Button} from '../ui/Button';
import {coreApi} from '../../lib/apiClient';
import {commercialMutation} from '../../services/commercialMfaService';
import {ShieldCheck,History,RefreshCw} from 'lucide-react';

type Caso={idRecuperacion:number;idComision:number;idSolicitud:number;codigoComision:string;codigoVenta:string;asesor:string;moneda:string;montoComision:number;montoPagado:number;estado:string;decision:string|null;montoAutorizado:number|null;motivo:string|null;responsable:string|null;fechaDecision:string|null;creadoEn:string};
type Evento={id:number;idSolicitud:number;evento:string;estadoPrevio:string;responsable:string|null;fecha:string};
type Decision='NO_RECUPERAR'|'PARCIAL'|'TOTAL';
const ruta='/crm/asesores-fundamentos';
const estados:Record<string,string>={PENDIENTE_EVALUACION:'Por evaluar',REQUIERE_CONCILIACION:'Requiere conciliación',SIN_RECUPERACION:'Sin recuperación',RECUPERACION_AUTORIZADA:'Recuperación autorizada'};
const eventos:Record<string,string>={BLOQUEO:'Bloqueo por solicitud',RECHAZADA:'Solicitud rechazada',CANCELADA:'Solicitud cancelada',ANULACION_ECONOMICA:'Comisión anulada',REVISION_DESEMBOLSO:'Revisión de desembolso',RECUPERACION_POR_EVALUAR:'Recuperación por evaluar'};
const moneda=(n:number,c:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:c}).format(n);
const campo='mt-1 w-full rounded-lg border border-brand-200 bg-white px-3 py-2 text-sm text-brand-900';

export function HistorialAnulacionComision({id,onCerrar}:{id:string;onCerrar:()=>void}){
 const [items,setItems]=useState<Evento[]|null>(null),[error,setError]=useState('');
 useEffect(()=>{const a=new AbortController();void coreApi.get<Evento[]>(ruta+'/comisiones/'+id+'/anulaciones',{cache:'no-store',signal:a.signal}).then(r=>{if(!a.signal.aborted)setItems(r);}).catch(e=>{if(!a.signal.aborted)setError(e instanceof Error?e.message:'No fue posible consultar.');});return()=>a.abort();},[id]);
 return <Card className="mt-4 p-5"><div className="flex flex-wrap items-center justify-between gap-2"><h3 className="flex items-center gap-2 font-semibold text-brand-900"><History className="h-5 w-5"/>Historial de anulación de comisión</h3><Button size="sm" onClick={onCerrar}>Cerrar</Button></div>
 {error?<p role="alert" className="mt-3 text-sm text-rose-700">{error}</p>:items===null?<p className="mt-3 text-sm text-brand-500">Consultando historial…</p>:items.length===0?<p className="mt-3 text-sm text-brand-500">No existen eventos de anulación registrados.</p>:<div className="mt-4 space-y-2">{items.map(e=><div key={e.id} className="rounded-lg border border-brand-100 p-3"><p className="font-medium text-brand-900">{eventos[e.evento]??e.evento}</p><p className="text-xs text-brand-600">Solicitud #{e.idSolicitud} · Estado económico previo: {e.estadoPrevio}</p><p className="text-xs text-brand-500">{e.responsable||'Sistema / responsable no informado'} · {new Date(e.fecha).toLocaleString('es-PE',{timeZone:'America/Lima'})}</p></div>)}</div>}</Card>;
}
function Resolver({caso,onGuardado,onCancelar}:{caso:Caso;onGuardado:()=>void;onCancelar:()=>void}){
 const [decision,setDecision]=useState<Decision>('NO_RECUPERAR'),[parcial,setParcial]=useState(''),[motivo,setMotivo]=useState(''),[acepta,setAcepta]=useState(false),[busy,setBusy]=useState(false),[error,setError]=useState('');
 const total=Number(caso.montoPagado),monto=decision==='NO_RECUPERAR'?'0':decision==='TOTAL'?String(total):parcial;
 const valido=decision!=='PARCIAL'||(Number.isFinite(Number(parcial))&&Number(parcial)>0&&Number(parcial)<total);
 async function guardar(e:FormEvent){e.preventDefault();if(busy||!valido||!acepta)return;setBusy(true);setError('');try{await commercialMutation(0,'ASESOR_RECUPERAR',ruta+'/recuperaciones/decidir','POST',{idRecuperacion:caso.idRecuperacion,decision,monto,motivo:motivo.trim()});onGuardado();}catch(e){setError(e instanceof Error?e.message:'No se pudo registrar la decisión.');}finally{setBusy(false);}}
 return <form className="mt-4 space-y-3 rounded-xl border border-brand-200 bg-brand-50/30 p-4" onSubmit={guardar}>
 <h4 className="font-semibold text-brand-900">Evaluación individual · {caso.codigoComision}</h4>
 <fieldset disabled={busy} className="space-y-3"><label className="block text-xs font-medium text-brand-700">Decisión<select className={campo} value={decision} onChange={e=>{setDecision(e.target.value as Decision);setAcepta(false);}}><option value="NO_RECUPERAR">Mantener la comisión pagada</option><option value="PARCIAL">Autorizar recuperación parcial</option><option value="TOTAL">Autorizar recuperación total</option></select></label>
 {decision==='PARCIAL'&&<label className="block text-xs font-medium text-brand-700">Importe autorizado ({caso.moneda})<input className={campo} type="number" min="0.01" max={(total-0.01).toFixed(2)} step="0.01" required value={parcial} onChange={e=>{setParcial(e.target.value);setAcepta(false);}}/></label>}
 <div className="rounded-lg bg-white p-3"><p className="text-xs text-brand-600">Recuperación a autorizar (no cobrada)</p><p className="text-xl font-semibold text-brand-900">{moneda(Number(monto)||0,caso.moneda)}</p></div>
 <label className="block text-xs font-medium text-brand-700">Sustento contractual y decisión administrativa<textarea className={campo} required minLength={20} maxLength={500} value={motivo} onChange={e=>{setMotivo(e.target.value);setAcepta(false);}}/></label>
 <label className="flex items-start gap-2 text-sm text-brand-700"><input type="checkbox" checked={acepta} onChange={e=>setAcepta(e.target.checked)}/><span>Confirmo que revisé el acuerdo aplicable y que esta decisión está autorizada. No se descontará el sueldo ni se registrará un ingreso automático.</span></label></fieldset>
 {error&&<p role="alert" className="text-sm text-rose-700">{error}</p>}
 <div className="flex gap-2"><Button variant="primary" type="submit" disabled={busy||!valido||!acepta||motivo.trim().length<20}>{busy?'Confirmando…':'Confirmar con MFA'}</Button><Button type="button" disabled={busy} onClick={onCancelar}>Cancelar</Button></div></form>;
}
export function RecuperacionesComisionesPanel({onCambio}:{onCambio:()=>void}){
 const [items,setItems]=useState<Caso[]|null>(null),[error,setError]=useState(''),[revision,setRevision]=useState(0),[seleccion,setSeleccion]=useState<number|null>(null),[filtro,setFiltro]=useState('TODAS'),[mensaje,setMensaje]=useState('');
 useEffect(()=>{const a=new AbortController();setItems(null);setError('');void coreApi.get<Caso[]>(ruta+'/recuperaciones',{cache:'no-store',signal:a.signal}).then(r=>{if(!a.signal.aborted)setItems(r);}).catch(e=>{if(!a.signal.aborted)setError(e instanceof Error?e.message:'No fue posible consultar.');});return()=>a.abort();},[revision]);
 const guardar=()=>{setSeleccion(null);setMensaje('Decisión registrada correctamente. No se ha cobrado dinero ni aplicado descuentos.');setRevision(v=>v+1);onCambio();};
 const filtrados=(items??[]).filter(x=>filtro==='TODAS'||x.estado===filtro);
 return <div className="space-y-4">
 {mensaje&&<p role="status" className="rounded-lg bg-emerald-50 p-3 text-sm text-emerald-700">{mensaje}</p>}
 <Card className="p-5"><div className="flex flex-wrap items-start justify-between gap-3"><div><h2 className="flex items-center gap-2 font-semibold text-brand-900"><ShieldCheck className="h-5 w-5"/>Recuperaciones de comisiones</h2><p className="mt-1 text-sm text-brand-600">Evalúa comisiones pagadas de ventas anuladas. El egreso original se conserva.</p></div><Button size="sm" icon={RefreshCw} disabled={seleccion!==null} onClick={()=>{setRevision(v=>v+1);onCambio();}}>Actualizar</Button></div>
 <div className="mt-4 grid gap-2 sm:grid-cols-2 lg:grid-cols-4">{Object.entries(estados).map(([k,v])=><div key={k} className="rounded-lg bg-brand-50 p-3"><p className="text-xs text-brand-600">{v}</p><p className="text-xl font-semibold text-brand-900">{items===null?'—':items.filter(x=>x.estado===k).length}</p></div>)}</div>
 <div className="mt-4 flex flex-wrap gap-2">{[['TODAS','Todas'],...Object.entries(estados)].map(([k,v])=><button type="button" key={k} disabled={seleccion!==null} aria-pressed={filtro===k} onClick={()=>setFiltro(k)} className={'rounded-full border px-3 py-1.5 text-xs font-semibold '+(filtro===k?'bg-brand-900 text-white border-brand-900':'border-brand-200 text-brand-700')}>{v}</button>)}</div>
 {error?<p role="alert" className="mt-4 text-sm text-rose-700">{error}</p>:items===null?<p className="mt-4 text-sm text-brand-500">Consultando casos…</p>:filtrados.length===0?<div className="mt-4 rounded-xl border border-brand-100 p-8 text-center"><p className="font-semibold text-brand-900">Sin casos de recuperación</p><p className="mt-1 text-sm text-brand-500">No hay comisiones afectadas que coincidan con el filtro.</p></div>:<div className="mt-4 space-y-3">{filtrados.map(c=><div key={c.idRecuperacion} className="rounded-xl border border-brand-100 p-4"><div className="flex flex-wrap justify-between gap-2"><div><p className="text-xs text-brand-500">{c.codigoComision} · {c.codigoVenta} · Solicitud #{c.idSolicitud}</p><p className="mt-1 font-semibold text-brand-900">{c.asesor}</p></div><span className="h-fit rounded-full bg-brand-50 px-3 py-1 text-xs font-semibold text-brand-700">{estados[c.estado]??c.estado}</span></div><div className="mt-3 grid gap-2 sm:grid-cols-3">{[['Comisión original',c.montoComision],['Desembolso confirmado',c.montoPagado],['Recuperación autorizada',c.montoAutorizado]].map(([k,v])=><div key={String(k)} className="rounded-lg bg-brand-50/60 p-3"><p className="text-xs text-brand-500">{k}</p><p className="font-semibold text-brand-900">{v===null?'—':moneda(Number(v),c.moneda)}</p></div>)}</div>
 {c.estado==='REQUIERE_CONCILIACION'&&<p className="mt-3 text-sm text-amber-800">Existe evidencia de desembolso pendiente o inconsistente. No se puede autorizar una recuperación hasta conciliarla.</p>}
 {c.motivo&&<div className="mt-3 text-sm text-brand-700"><p className="break-words">{c.motivo}</p><p className="mt-1 text-xs text-brand-500">{c.responsable||'Responsable no disponible'} · {c.fechaDecision?new Date(c.fechaDecision).toLocaleString('es-PE',{timeZone:'America/Lima'}):''}</p></div>}
 {c.estado==='PENDIENTE_EVALUACION'&&seleccion!==c.idRecuperacion&&<Button className="mt-3" disabled={seleccion!==null} onClick={()=>{setSeleccion(c.idRecuperacion);setMensaje('');}}>Evaluar recuperación</Button>}
 {seleccion===c.idRecuperacion&&<Resolver key={c.idRecuperacion} caso={c} onGuardado={guardar} onCancelar={()=>setSeleccion(null)}/>}
 </div>)}</div>}
 <p className="mt-4 text-xs text-brand-500">La autorización es una decisión económica, no un cobro. El registro de recuperaciones efectivas se integrará con Finanzas.</p></Card></div>;
}
