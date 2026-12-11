import {useEffect,useRef,useState} from 'react';
import {useLocation,useNavigate} from 'react-router-dom';
import {BellIcon,CheckCheckIcon,RefreshCwIcon,AlertCircleIcon,InfoIcon,XIcon} from 'lucide-react';
import {portalCoreGet} from '../../lib/portalCoreApi';
import {getPortalSessionUser} from '../../lib/portalSession';
import {leerAlertas,marcarAlertas,eventoLecturas} from '../../lib/alertasLeidas';
import type {PortalAlertaReal,PortalAlertasResponse} from '../../types/portal-documentos-alertas';
const permitida=(ruta:string)=>['/portal/cronograma','/portal/pagos','/portal/documentos'].includes(ruta)||/^\/portal\/pagos\?reintento=\d+$/.test(ruta)||/^\/portal\/cronograma\?venta=[1-9]\d{0,17}$/.test(ruta);
const claveAlerta=(a:PortalAlertaReal)=>a.id+':'+a.tipo;
export function PortalNotificationsBell(){
 const usuario=getPortalSessionUser()?.idUsuario;
 const navigate=useNavigate(),location=useLocation();
 const [open,setOpen]=useState(false),[items,setItems]=useState<PortalAlertaReal[]>([]),[leidas,setLeidas]=useState<string[]>(()=>usuario?leerAlertas(usuario):[]),[error,setError]=useState(false),[loading,setLoading]=useState(true),[version,setVersion]=useState(0);
 const root=useRef<HTMLDivElement>(null);
 useEffect(()=>{setOpen(false)},[location.pathname,location.search]);
 useEffect(()=>{setItems([]);setLeidas(usuario?leerAlertas(usuario):[])},[usuario]);
 useEffect(()=>{if(!usuario)return;const abort=new AbortController();let ocupado=false;
 const actualizar=async()=>{if(ocupado||abort.signal.aborted||document.visibilityState==='hidden')return;ocupado=true;setLoading(true);
 try{const r=await portalCoreGet<PortalAlertasResponse>('/portal-cliente/alertas',abort.signal);if(!abort.signal.aborted&&getPortalSessionUser()?.idUsuario===usuario){setItems((r.items??[]).filter(x=>x.tipo!=='ATENCION_PREPAGO').sort((a,b)=>(Date.parse(b.fechaEvento??'')||0)-(Date.parse(a.fechaEvento??'')||0)||a.id.localeCompare(b.id)));setError(false)}}
 catch{if(!abort.signal.aborted)setError(true)}
 finally{ocupado=false;if(!abort.signal.aborted)setLoading(false)}};
 void actualizar();const timer=window.setInterval(()=>void actualizar(),45000);const foco=()=>void actualizar();window.addEventListener('focus',foco);document.addEventListener('visibilitychange',foco);
 return()=>{abort.abort();window.clearInterval(timer);window.removeEventListener('focus',foco);document.removeEventListener('visibilitychange',foco)}},[usuario,version,location.pathname]);
 useEffect(()=>{if(!open)return;const fuera=(e:PointerEvent)=>{if(!root.current?.contains(e.target as Node))setOpen(false)};const escape=(e:KeyboardEvent)=>{if(e.key==='Escape')setOpen(false)};document.addEventListener('pointerdown',fuera);document.addEventListener('keydown',escape);return()=>{document.removeEventListener('pointerdown',fuera);document.removeEventListener('keydown',escape)}},[open]);
 const visibles=items.filter(a=>!leidas.includes(claveAlerta(a)));
 const pendientes=visibles.length;
 useEffect(()=>{if(!usuario)return;const sync=()=>setLeidas(leerAlertas(usuario));window.addEventListener(eventoLecturas,sync);window.addEventListener('storage',sync);return()=>{window.removeEventListener(eventoLecturas,sync);window.removeEventListener('storage',sync)}},[usuario]);
 const marcar=(ids:string[])=>{if(usuario)setLeidas(marcarAlertas(usuario,ids))};
 const abrir=(a:PortalAlertaReal)=>{marcar([claveAlerta(a)]);if(permitida(a.ruta)){setOpen(false);navigate(a.ruta)}};
 if(!usuario)return null;
 return <div ref={root} className="relative shrink-0"><button type="button" className="relative flex h-10 w-10 items-center justify-center rounded-field border border-slateux-200 text-ink-700 hover:bg-slateux-50 focus-visible:ring-2 focus-visible:ring-brass-400" aria-label={pendientes?'Notificaciones, '+pendientes+' sin leer':'Notificaciones'} aria-expanded={open} onClick={()=>{setOpen(v=>!v);if(!open)setVersion(n=>n+1)}}><BellIcon className="h-5 w-5"/>{pendientes>0&&<span className="absolute -right-1 -top-1 min-w-5 rounded-full bg-danger-600 px-1 py-0.5 text-center text-[10px] font-bold text-white">{pendientes>99?'99+':pendientes}</span>}</button>
 {open&&<section aria-label="Notificaciones de mi cuenta" className="fixed left-3 right-3 top-[4.5rem] z-50 overflow-hidden rounded-xl border border-slateux-200 bg-white shadow-xl sm:absolute sm:left-auto sm:right-0 sm:top-full sm:mt-3 sm:w-[390px]">
 <div className="border-b border-slateux-200 px-4 py-4"><div className="flex items-start justify-between gap-2"><div><h2 className="text-sm font-bold text-ink-800">Notificaciones</h2><p className="mt-1 text-xs text-slateux-500">{pendientes} sin leer · Tus operaciones</p></div><button aria-label="Cerrar notificaciones" onClick={()=>setOpen(false)} className="rounded p-1 text-slateux-500"><XIcon className="h-4 w-4"/></button></div><div className="mt-3 flex items-center justify-between gap-2"><button className="inline-flex items-center gap-1 text-xs font-medium text-ink-700 disabled:opacity-50" disabled={!pendientes} onClick={()=>marcar(items.map(claveAlerta))}><CheckCheckIcon className="h-4 w-4"/> Marcar todas como leídas</button><button className="rounded p-1 text-ink-700 disabled:opacity-50" aria-label="Actualizar notificaciones" disabled={loading} onClick={()=>setVersion(n=>n+1)}><RefreshCwIcon className={'h-4 w-4 '+(loading?'animate-spin':'')}/></button></div></div>
 {error&&<p role="alert" className="p-3 text-xs text-danger-700">No se pudieron actualizar las notificaciones.</p>}
 <div className="max-h-[60vh] overflow-y-auto divide-y divide-slateux-100">{visibles.length===0?<p className="p-6 text-center text-sm text-slateux-500">{loading?'Consultando…':'No tienes notificaciones sin leer.'}</p>:visibles.map(a=><button type="button" key={a.id} onClick={()=>abrir(a)} className={'flex w-full gap-3 p-4 text-left hover:bg-slateux-50 '+(!leidas.includes(claveAlerta(a))?'bg-slateux-50/70':'bg-white')}><span className={'shrink-0 rounded-lg p-2 '+(a.nivel==='critico'?'bg-danger-50 text-danger-700':'bg-slateux-100 text-ink-700')}>{a.nivel==='critico'?<AlertCircleIcon className="h-4 w-4"/>:<InfoIcon className="h-4 w-4"/>}</span><span className="min-w-0 flex-1"><span className="flex items-center gap-2 text-xs font-semibold text-ink-800">{a.titulo}{!leidas.includes(claveAlerta(a))&&<span className="h-2 w-2 shrink-0 rounded-full bg-danger-500"/>}</span><span className="mt-1 block break-words text-xs leading-relaxed text-slateux-600">{a.detalle}</span><span className="mt-2 block text-xs font-semibold text-ink-800">{a.accion}</span></span></button>)}</div></section>}</div>;
}
