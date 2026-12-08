import {useEffect,useState,type ChangeEvent} from 'react';
import {RefreshCw,MessageSquare,UserRound,Save,Pencil,ImageIcon,CheckCircle2} from 'lucide-react';
import {PageHeader} from '../components/ui/PageHeader';
import {Card} from '../components/ui/Card';
import {Button} from '../components/ui/Button';
import {useAuth} from '../contexts/AuthContext';
import {coreApi} from '../lib/apiClient';

type Ticket={id:number;codigo:string;codigoVenta:string|null;cliente:string;categoria:string;asunto:string;descripcion:string;estado:'ABIERTO'|'EN_REVISION'|'RESUELTO';respuesta:string|null;creadoEn:string;tieneEvidencia?:boolean};
type Perfil={idAsesor:number;nombre:string;descripcion:string;foto:string|null};
const estados={ABIERTO:'Recibida',EN_REVISION:'En revisión',RESUELTO:'Resuelta'};
const categorias:Record<string,string>={PAGOS:'Pagos y vouchers',CRONOGRAMA:'Cronograma',DOCUMENTOS:'Documentos',LOTE:'Mi lote',ACCESO:'Acceso',ERROR:'Fallo técnico',OTRO:'Otro'};
const field='mt-2 w-full rounded-lg border border-brand-200 bg-white px-3 py-2 text-sm text-brand-900';
function fecha(s:string){return new Date(s).toLocaleString('es-PE',{timeZone:'America/Lima',dateStyle:'short',timeStyle:'short'});}
function EvidenciaTicket({id}:{id:number}){
 const [imagen,setImagen]=useState<string|null>(null),[cargando,setCargando]=useState(false),[error,setError]=useState('');
 async function ver(){setCargando(true);setError('');try{const r=await coreApi.get<{imagen:string}>('/gestion-soporte/tickets/'+id+'/evidencia',{cache:'no-store'});setImagen(r.imagen);}catch(e){setError(e instanceof Error?e.message:'No fue posible consultar la imagen.');}finally{setCargando(false)}}
 return <div className="space-y-2 rounded-lg border border-brand-100 p-3">{imagen?<><img src={imagen} alt="Evidencia del cliente" className="max-h-[500px] max-w-full rounded-md object-contain"/><Button size="sm" onClick={()=>setImagen(null)}>Ocultar evidencia</Button></>:<Button size="sm" icon={ImageIcon} disabled={cargando} onClick={()=>void ver()}>{cargando?'Cargando…':'Ver evidencia adjunta'}</Button>}{error&&<p role="alert" className="text-xs text-rose-700">{error}</p>}</div>;
}
function EditorTicket({t,recargar}:{t:Ticket;recargar:()=>void}){
 const [respuesta,setRespuesta]=useState(t.respuesta??'');
 const [ocupado,setOcupado]=useState(false);
 const [error,setError]=useState('');
 async function guardar(estado:'EN_REVISION'|'RESUELTO'){
  if(ocupado)return;setError('');setOcupado(true);
  try{await coreApi.post('/gestion-soporte/tickets/'+t.id,{estado,respuesta:respuesta.trim()});recargar();}
  catch(e){setError(e instanceof Error?e.message:'No se pudo guardar la respuesta.');}
  finally{setOcupado(false);}
 }
 return <div className="space-y-3 border-t border-brand-100 pt-4">
  <p className="whitespace-pre-wrap break-words text-sm leading-relaxed text-brand-700">{t.descripcion}</p>
  {t.tieneEvidencia&&<EvidenciaTicket id={t.id}/>}
  {t.estado==='RESUELTO'?<div className="rounded-lg bg-emerald-50 p-3"><p className="text-xs font-semibold text-emerald-800">Respuesta enviada</p><p className="mt-1 whitespace-pre-wrap break-words text-sm text-brand-800">{t.respuesta}</p></div>:<>
   <label className="block text-xs font-medium text-brand-700">Respuesta visible para el cliente<textarea className={field+' min-h-24'} value={respuesta} maxLength={2000} disabled={ocupado} onChange={e=>setRespuesta(e.target.value)}/></label>
   {error&&<p role="alert" className="text-sm text-rose-700">{error}</p>}
   <div className="flex flex-wrap gap-2"><Button disabled={ocupado} onClick={()=>void guardar('EN_REVISION')}>Guardar en revisión</Button><Button variant="success" disabled={ocupado||respuesta.trim().length<5} onClick={()=>void guardar('RESUELTO')}>Resolver solicitud</Button></div>
  </>}
 </div>;
}
function EditorPerfil({p,onGuardado}:{p:Perfil;onGuardado:(perfil:Perfil)=>void}){
 const [descripcion,setDescripcion]=useState(p.descripcion);
 const [foto,setFoto]=useState(p.foto);
 const [editando,setEditando]=useState(false);
 const [ocupado,setOcupado]=useState(false);
 const [leyendo,setLeyendo]=useState(false);
 const [error,setError]=useState('');
 const [ok,setOk]=useState('');
 function editar(){setDescripcion(p.descripcion);setFoto(p.foto);setError('');setOk('');setEditando(true);}
 function cancelar(){setDescripcion(p.descripcion);setFoto(p.foto);setError('');setOk('');setEditando(false);}
 function cargar(e:ChangeEvent<HTMLInputElement>){
  if(!editando||ocupado||leyendo)return;
  const f=e.target.files?.[0];if(!f)return;setError('');setOk('');
  if(!['image/jpeg','image/png','image/webp'].includes(f.type)||f.size>200000||f.size===0){setError('Selecciona JPG, PNG o WEBP de máximo 200 KB.');e.target.value='';return;}
  setLeyendo(true);
  const reader=new FileReader();reader.onload=()=>{if(typeof reader.result==='string')setFoto(reader.result);setLeyendo(false);};reader.onerror=()=>{setError('No se pudo leer la fotografía.');setLeyendo(false);};reader.readAsDataURL(f);
 }
 async function guardar(){
  if(!editando||ocupado||leyendo)return;
  setOcupado(true);setError('');setOk('');
  try{const texto=descripcion.trim();await coreApi.post('/gestion-soporte/perfiles/'+p.idAsesor,{descripcion:texto,foto});setDescripcion(texto);onGuardado({...p,descripcion:texto,foto});setEditando(false);setOk('Perfil guardado correctamente.');}
  catch(e){setError(e instanceof Error?e.message:'No se pudo guardar.');}
  finally{setOcupado(false);}
 }
 return <Card className="p-5">
  <div className="flex flex-wrap items-start gap-4">
   <div className="flex h-20 w-20 shrink-0 items-center justify-center overflow-hidden rounded-xl bg-brand-50 text-brand-500">{foto?<img src={foto} alt={'Foto de '+p.nombre} className="h-full w-full object-cover"/>:<UserRound className="h-8 w-8"/>}</div>
   <div className="min-w-0 flex-1"><h3 className="font-semibold text-brand-900">{p.nombre}</h3><p className="mt-1 text-xs text-brand-500">Perfil visible a sus clientes asignados.</p>
    {editando?<><input type="file" accept="image/jpeg,image/png,image/webp" className="mt-2 max-w-full text-xs" disabled={ocupado||leyendo} onChange={cargar}/>{foto&&<button type="button" className="mt-2 block text-xs text-rose-700" onClick={()=>setFoto(null)} disabled={ocupado||leyendo}>Quitar foto</button>}</>:<p className="mt-2 text-xs font-medium text-brand-500">{p.foto?'Fotografía registrada':'Sin fotografía registrada'}</p>}
   </div>
  </div>
  <label className="mt-4 block text-xs font-medium text-brand-700">Descripción comercial<textarea className={field+' min-h-28 leading-relaxed read-only:bg-brand-50/60 read-only:text-brand-700'} maxLength={600} value={descripcion} readOnly={!editando} disabled={ocupado} onChange={e=>setDescripcion(e.target.value)} placeholder="Sin descripción registrada"/></label>
  {editando&&<p className="mt-1 text-right text-xs text-brand-400">{descripcion.length}/600</p>}
  {error&&<p role="alert" className="mt-2 text-sm text-rose-700">{error}</p>}
  {ok&&<p role="status" className="mt-3 flex items-center gap-2 text-sm font-medium text-emerald-700"><CheckCircle2 className="h-4 w-4"/>{ok}</p>}
  <div className="mt-4 flex flex-wrap gap-2">
   {editando?<><Button variant="primary" icon={Save} disabled={ocupado||leyendo} onClick={()=>void guardar()}>{ocupado?'Guardando…':'Guardar perfil'}</Button><Button disabled={ocupado||leyendo} onClick={cancelar}>Cancelar</Button></>:<Button variant="secondary" icon={Pencil} onClick={editar}>{p.foto||p.descripcion?'Editar perfil':'Configurar perfil'}</Button>}
  </div>
 </Card>;
}
export function MesaAyuda(){
 const {user}=useAuth();
 const autorizado=user.roles.includes('Administrador')||user.roles.includes('Gerencia');
 const [tab,setTab]=useState<'tickets'|'perfiles'>('tickets');
 const [tickets,setTickets]=useState<Ticket[]>([]);
 const [perfiles,setPerfiles]=useState<Perfil[]>([]);
 const [filtro,setFiltro]=useState<'TODOS'|Ticket['estado']>('TODOS');
 const [revision,setRevision]=useState(0);
 const [loading,setLoading]=useState(true);
 const [error,setError]=useState('');
 const recargar=()=>setRevision(v=>v+1);
 useEffect(()=>{if(!autorizado)return;const abort=new AbortController();setLoading(true);setError('');
  const consulta=tab==='tickets'?coreApi.get<{items:Ticket[]}>('/gestion-soporte/tickets',{signal:abort.signal,cache:'no-store'}).then(r=>{if(!abort.signal.aborted)setTickets(r.items)}):coreApi.get<{items:Perfil[]}>('/gestion-soporte/perfiles',{signal:abort.signal,cache:'no-store'}).then(r=>{if(!abort.signal.aborted)setPerfiles(r.items)});
  void consulta.catch(e=>{if(!abort.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar la información.')}).finally(()=>{if(!abort.signal.aborted)setLoading(false)});return()=>abort.abort();
 },[autorizado,tab,revision]);
 if(!autorizado)return <p role="alert" className="rounded-lg border border-rose-200 bg-white p-5 text-sm text-rose-700">No tienes autorización para gestionar soporte.</p>;
 const visibles=tickets.filter(t=>filtro==='TODOS'||t.estado===filtro);
 return <div className="space-y-5">
  <PageHeader title="Mesa de ayuda" description="Atiende solicitudes del portal y administra los perfiles comerciales visibles para clientes." actions={<Button icon={RefreshCw} disabled={loading} onClick={recargar}>Actualizar</Button>}/>
  <div className="flex flex-wrap gap-2">{([{id:'tickets',label:'Solicitudes de clientes',Icon:MessageSquare},{id:'perfiles',label:'Perfiles de asesores',Icon:UserRound}] as const).map(({id,label,Icon})=><Button key={id} variant={tab===id?'primary':'secondary'} icon={Icon} onClick={()=>setTab(id)} aria-pressed={tab===id}>{label}</Button>)}</div>
  {loading?<Card className="p-6"><p role="status" className="text-sm text-brand-500">Consultando información…</p></Card>:error?<Card className="p-6"><p role="alert" className="text-sm text-rose-700">{error}</p></Card>:tab==='tickets'?<>
   <div className="grid gap-3 sm:grid-cols-3">{(Object.entries(estados) as [Ticket['estado'],string][]).map(([k,label])=><Card key={k} className="p-4"><p className="text-xs text-brand-500">{label}</p><p className="mt-1 text-2xl font-semibold text-brand-900">{tickets.filter(t=>t.estado===k).length}</p></Card>)}</div>
   <div className="flex flex-wrap gap-2">{(['TODOS','ABIERTO','EN_REVISION','RESUELTO'] as const).map(e=><Button key={e} size="sm" variant={filtro===e?'primary':'secondary'} onClick={()=>setFiltro(e)}>{e==='TODOS'?'Todas':estados[e]}</Button>)}</div>
   {!visibles.length?<Card className="p-8 text-center text-sm text-brand-500">No hay solicitudes en esta selección.</Card>:<div className="space-y-3">{visibles.map(t=><Card key={t.id} className="p-4 sm:p-5"><details><summary className="flex cursor-pointer list-none flex-wrap items-start justify-between gap-3"><div className="min-w-0"><p className="text-xs text-brand-500">{t.codigo} · {fecha(t.creadoEn)} · {categorias[t.categoria]??t.categoria}</p><h3 className="mt-1 break-words font-semibold text-brand-900">{t.asunto}</h3><p className="mt-1 text-xs text-brand-600">{t.cliente} · {t.codigoVenta??'Consulta general'}</p></div><span className={'rounded-full px-3 py-1 text-xs font-medium '+(t.estado==='RESUELTO'?'bg-emerald-50 text-emerald-700':'bg-brand-50 text-brand-700')}>{estados[t.estado]}</span></summary><div className="mt-4"><EditorTicket key={t.id+'-'+t.estado+'-'+(t.respuesta??'')} t={t} recargar={recargar}/></div></details></Card>)}</div>}
  </>:<div className="grid gap-4 xl:grid-cols-2">{perfiles.length?perfiles.map(p=><EditorPerfil key={p.idAsesor} p={p} onGuardado={actualizado=>setPerfiles(prev=>prev.map(x=>x.idAsesor===actualizado.idAsesor?actualizado:x))}/>):<Card className="p-6 text-sm text-brand-500">No hay asesores operativos.</Card>}</div>}
 </div>;
}
