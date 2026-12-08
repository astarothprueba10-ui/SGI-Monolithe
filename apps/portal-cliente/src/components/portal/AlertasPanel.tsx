import {useEffect,useMemo,useState} from 'react';
import {Link,useNavigate} from 'react-router-dom';
import {ArrowRightIcon,BellRingIcon,CircleAlertIcon,InfoIcon,RefreshCwIcon,TriangleAlertIcon,ChevronDownIcon,ChevronUpIcon} from 'lucide-react';
import {portalCoreGet} from '../../lib/portalCoreApi';
import {ApiError} from '../../lib/apiClient';
import type {PortalAlertasResponse,PortalAlertaReal,NivelAlertaPortal} from '../../types/portal-documentos-alertas';
import {Card} from '../ui/Card';
import {getPortalSessionUser} from '../../lib/portalSession';
import {leerAlertas,eventoLecturas} from '../../lib/alertasLeidas';

const estilos:Record<NivelAlertaPortal,string>={
 critico:'border-l-danger-500 bg-danger-50/40',
 atencion:'border-l-warn-500 bg-warn-50/40',
 info:'border-l-slateux-300 bg-white'
};
const rutasPermitidas=new Set(['/portal/cronograma','/portal/pagos','/portal/documentos']);
const fechaValida=(fecha?:string|null)=>fecha&&/^\d{4}-\d{2}-\d{2}$/.test(fecha)?fecha:null;
function fechaMostrar(fecha:string){
 if(!fecha)return 'Sin fecha registrada';
 const d=new Date(fecha+'T12:00:00Z');
 return Number.isNaN(d.getTime())?'Sin fecha registrada':new Intl.DateTimeFormat('es-PE',{day:'2-digit',month:'short',year:'numeric',timeZone:'UTC'}).format(d);
}
const fechaTipo=(a:PortalAlertaReal)=>a.tipo==='CUOTA_VENCIDA'||a.tipo==='CUOTA_PROXIMA'?'Vencimiento':a.tipo==='DOCUMENTO_PUBLICADO'?'Publicación':a.tipo==='VOUCHER_RECHAZADO'||a.tipo==='ATENCION_PREPAGO'?'Revisión':'Registro';

function Aviso({a}:{a:PortalAlertaReal}){
 const [expandido,setExpandido]=useState(false);
 const Icon=a.nivel==='critico'?CircleAlertIcon:a.nivel==='atencion'?TriangleAlertIcon:InfoIcon;
 const iconColor=a.nivel==='critico'?'text-danger-700':a.nivel==='atencion'?'text-warn-700':'text-ink-700';
 const accion=a.tipo==='VOUCHER_RECHAZADO'?'Nuevo comprobante':a.accion;
 return <li className={'min-w-0 rounded-md border border-slateux-200 border-l-[3px] p-3 '+estilos[a.nivel]}>
  <div className="flex min-w-0 items-start gap-2">
   <Icon className={'mt-0.5 h-4 w-4 shrink-0 '+iconColor}/>
   <div className="min-w-0 flex-1">
    <p className="break-words text-[13px] font-semibold leading-snug text-ink-800">{a.titulo}</p>
    {a.fechaEvento&&<p className="mt-0.5 text-[10px] text-slateux-600">{fechaTipo(a)}</p>}
    <p className={'mt-1 break-words text-xs leading-relaxed text-slateux-600 '+(expandido?'whitespace-pre-wrap':'line-clamp-2')}>{a.detalle}</p>
    <div className="mt-2 flex flex-wrap items-center gap-x-3 gap-y-1">
     {(rutasPermitidas.has(a.ruta)||/^\/portal\/pagos\?reintento=\d+$/.test(a.ruta)||/^\/portal\/cronograma\?venta=[1-9]\d{0,17}$/.test(a.ruta))&&<Link to={a.ruta} className="inline-flex max-w-full items-center gap-1 text-xs font-semibold text-ink-700 hover:underline"><span className="min-w-0 break-words">{accion}</span><ArrowRightIcon className="h-3.5 w-3.5 shrink-0"/></Link>}
     <button type="button" aria-expanded={expandido} onClick={()=>setExpandido(v=>!v)} className="text-[11px] font-medium text-slateux-600 hover:underline">{expandido?'Ver menos':'Detalle'}</button>
    </div>
   </div>
  </div>
 </li>;
}
export function AlertasPanel(){
 const navigate=useNavigate();
 const usuario=getPortalSessionUser()?.idUsuario;
 const [leidas,setLeidas]=useState<string[]>(()=>usuario?leerAlertas(usuario):[]);
 useEffect(()=>{const sync=()=>setLeidas(usuario?leerAlertas(usuario):[]);sync();window.addEventListener(eventoLecturas,sync);window.addEventListener('storage',sync);return()=>{window.removeEventListener(eventoLecturas,sync);window.removeEventListener('storage',sync)}},[usuario]);
 const visibles=(datos:PortalAlertasResponse|null)=>(datos?.items??[]).filter(x=>x.tipo!=='ATENCION_PREPAGO'&&!(x.tipo==='VOUCHER_RECHAZADO'&&leidas.includes(x.id+':'+x.tipo)));
 const [datos,setDatos]=useState<PortalAlertasResponse|null>(null);
 const [error,setError]=useState<string|null>(null);
 const [cargando,setCargando]=useState(true);
 const [version,setVersion]=useState(0);
 const [cerrados,setCerrados]=useState<string[]>([]);
 useEffect(()=>{
  const abort=new AbortController();let ocupado=false;
  const actualizar=async()=>{
   if(ocupado||abort.signal.aborted||document.visibilityState==='hidden')return;
   ocupado=true;setCargando(true);setError(null);
   try{const v=await portalCoreGet<PortalAlertasResponse>('/portal-cliente/alertas',abort.signal);if(!abort.signal.aborted)setDatos(v)}
   catch(e:unknown){if(abort.signal.aborted)return;if(e instanceof ApiError&&e.status===401){navigate('/login',{replace:true});return}setError(e instanceof Error?e.message:'No se pudieron consultar las alertas.')}
   finally{ocupado=false;if(!abort.signal.aborted)setCargando(false)}
  };
  void actualizar();
  const foco=()=>void actualizar();
  const timer=window.setInterval(foco,45000);
  window.addEventListener('focus',foco);document.addEventListener('visibilitychange',foco);
  return()=>{abort.abort();window.removeEventListener('focus',foco);document.removeEventListener('visibilitychange',foco);window.clearInterval(timer)};
 },[version,navigate]);
 const grupos=useMemo(()=>{
  const mapa=new Map<string,PortalAlertaReal[]>();
  for(const a of visibles(datos)){const key=fechaValida(a.fechaEvento)??'';mapa.set(key,[...(mapa.get(key)??[]),a])}
  return [...mapa.entries()].sort(([a],[b])=>b.localeCompare(a));
 },[datos,leidas]);
 return <Card as="section" className="overflow-hidden">
  <div className="flex items-center justify-between gap-2 bg-ink-800 px-4 py-3 text-white">
   <div className="flex min-w-0 items-center gap-2"><BellRingIcon className="h-4 w-4 shrink-0 text-brass-400"/><h2 className="text-sm font-semibold">Notificaciones y alertas</h2></div>
   <button type="button" aria-label="Actualizar notificaciones" disabled={cargando} onClick={()=>setVersion(v=>v+1)} className="flex h-8 w-8 shrink-0 items-center justify-center rounded-md hover:bg-white/10 disabled:opacity-60"><RefreshCwIcon className={'h-4 w-4 '+(cargando?'animate-spin':'')}/></button>
  </div>
  <div className="flex items-center justify-between gap-2 border-b border-slateux-200 px-4 py-2 text-xs text-slateux-600"><span>Avisos de tus compras</span>{datos&&<span className="font-semibold text-ink-800">{visibles(datos).length} activos</span>}</div>
  {error&&<p role="alert" className="px-4 py-3 text-xs text-danger-700">{error}{datos?' Se muestran los últimos avisos consultados.':''}</p>}
  {cargando&&!datos&&<p role="status" className="p-4 text-sm text-slateux-600">Consultando avisos…</p>}
  {!cargando&&!error&&datos&&visibles(datos).length===0&&<p className="p-4 text-sm text-slateux-600">No tienes alertas activas.</p>}
  {grupos.length>0&&<div tabIndex={0} aria-label="Lista de notificaciones por fecha" className="max-h-[min(64vh,520px)] overflow-y-auto overscroll-contain bg-slateux-50 [scrollbar-gutter:stable] focus-visible:outline-brass-500">
   {grupos.map(([fecha,items])=><section key={fecha||'sin-fecha'}>
    <button type="button" aria-expanded={!cerrados.includes(fecha)} onClick={()=>setCerrados(v=>v.includes(fecha)?v.filter(x=>x!==fecha):[...v,fecha])} className="sticky top-0 z-10 flex w-full items-center justify-between gap-2 border-b border-slateux-200 bg-white px-4 py-2 text-left text-xs font-bold text-ink-800"><span>{fechaMostrar(fecha)}</span><span className="flex items-center gap-2 text-slateux-600">{items.length}{cerrados.includes(fecha)?<ChevronDownIcon className="h-4 w-4"/>:<ChevronUpIcon className="h-4 w-4"/>}</span></button>
    {!cerrados.includes(fecha)&&<ul className="space-y-2 p-2.5">{items.map(a=><Aviso key={a.id+':'+a.tipo} a={a}/>)}</ul>}
   </section>)}
  </div>}
 </Card>;
}
