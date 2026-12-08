import {useEffect,useRef,useState,type FormEvent,type ChangeEvent} from 'react';
import {Link,useNavigate} from 'react-router-dom';
import {ChevronDownIcon,HeadphonesIcon,HelpCircleIcon,SendIcon,TicketIcon,ImageIcon,XIcon} from 'lucide-react';
import {PageHeader} from '../../components/portal/PageHeader';
import {Card,CardHeader} from '../../components/ui/Card';
import {Button} from '../../components/ui/Button';
import {portalCoreGet,portalCorePost} from '../../lib/portalCoreApi';
import {ApiError} from '../../lib/apiClient';
import {formatDate} from '../../utils/format';
import type {PortalVentaInmobiliaria} from '../../types/portal-lotes-contratos';

const temas={PAGOS:'Pagos y vouchers',CRONOGRAMA:'Cronograma y cuotas',DOCUMENTOS:'Documentos y contrato',LOTE:'Mi lote',ACCESO:'Acceso al portal',ERROR:'Fallo técnico o error',OTRO:'Otro'};
const estados={ABIERTO:'Recibida',EN_REVISION:'En revisión',RESUELTO:'Resuelta'};
type Ticket={id:number;codigo:string;codigoVenta:string|null;categoria:keyof typeof temas;asunto:string;descripcion:string;estado:keyof typeof estados;respuesta:string|null;creadoEn:string;tieneEvidencia?:boolean};
type Respuesta={items:Ticket[];lotes:PortalVentaInmobiliaria[]};
const preguntas=[
 {q:'¿Cómo registro el comprobante de un pago?',a:'En Pagos y vouchers selecciona tu operación y registra el comprobante siguiendo las instrucciones. El pago se refleja una vez validado por Finanzas.',to:'/portal/pagos',label:'Ir a Pagos y vouchers'},
 {q:'¿Qué hago si mi voucher fue observado o rechazado?',a:'Consulta el motivo registrado en Pagos y vouchers. Si está disponible la opción de subsanar, corrige los datos o adjunta el comprobante solicitado. Si no puedes hacerlo, reporta el problema aquí.',to:'/portal/pagos',label:'Ver mis pagos'},
 {q:'¿Dónde consulto mis cuotas o solicito una amortización?',a:'Ingresa al cronograma de tu lote para consultar cuotas, vencimientos y saldo. Las opciones de amortización disponibles dependen del estado de tu financiamiento.',to:'/portal/cronograma',label:'Ver cronograma'},
 {q:'¿Cómo descargo mi contrato o el plano del lote?',a:'En Documentos selecciona el lote y la categoría. Solo podrás descargar los documentos publicados para tu operación.',to:'/portal/documentos',label:'Ver documentos'},
 {q:'¿Cómo contacto a mi asesor comercial?',a:'En Mi asesor selecciona tu lote y utiliza los datos de contacto registrados. Si no tienes un asesor disponible, puedes crear una solicitud de ayuda.',to:'/portal/asesor',label:'Ir a Mi asesor'},
 {q:'¿Qué hago si encuentro un error en el portal?',a:'En el formulario elige Fallo técnico o error, indica la sección, qué intentabas realizar y el mensaje que apareció. No incluyas contraseñas, códigos de seguridad ni datos bancarios completos.'}
];
const field='mt-1.5 w-full rounded-lg border border-slateux-200 bg-white px-3 py-2.5 text-sm text-ink-800 outline-none focus:border-ink-700 focus:ring-2 focus:ring-brass-100';
function EvidenciaTicket({id}:{id:number}){
 const [imagen,setImagen]=useState<string|null>(null),[cargando,setCargando]=useState(false),[error,setError]=useState('');
 async function ver(){setCargando(true);setError('');try{const r=await portalCoreGet<{imagen:string}>('/portal-cliente/soporte/'+id+'/evidencia');setImagen(r.imagen);}catch{setError('No fue posible consultar la evidencia.');}finally{setCargando(false)}}
 return <div className="mt-3 space-y-2">{imagen?<><img src={imagen} alt="Evidencia adjunta a la solicitud" className="max-h-80 max-w-full rounded-lg border border-slateux-200 object-contain"/><Button size="sm" variant="secondary" onClick={()=>setImagen(null)}>Ocultar evidencia</Button></>:<Button size="sm" variant="secondary" disabled={cargando} onClick={()=>void ver()} icon={<ImageIcon className="h-4 w-4"/>}>{cargando?'Cargando…':'Ver evidencia adjunta'}</Button>}{error&&<p role="alert" className="text-xs text-danger-700">{error}</p>}</div>;
}
export function Soporte(){
 const navigate=useNavigate();
 const [datos,setDatos]=useState<Respuesta|null>(null);
 const [loading,setLoading]=useState(true);
 const [error,setError]=useState('');
 const [revision,setRevision]=useState(0);
 const [venta,setVenta]=useState('');
 const [categoria,setCategoria]=useState('ERROR');
 const [asunto,setAsunto]=useState('');
 const [descripcion,setDescripcion]=useState('');
 const [enviando,setEnviando]=useState(false);
 const [mensaje,setMensaje]=useState('');
 const [errorEnvio,setErrorEnvio]=useState('');
 const peticion=useRef<string|null>(null);
 const [evidencia,setEvidencia]=useState<{nombre:string;imagen:string}|null>(null),[leyendo,setLeyendo]=useState(false);
 const archivoRef=useRef<HTMLInputElement>(null);
 function seleccionarImagen(e:ChangeEvent<HTMLInputElement>){
  const f=e.target.files?.[0];if(!f)return;
  cambiar();
  if(!['image/jpeg','image/png'].includes(f.type)||f.size===0||f.size>1048576){setErrorEnvio('Selecciona una imagen JPG o PNG de hasta 1 MB.');e.target.value='';return;}
  setLeyendo(true);const reader=new FileReader();
  reader.onload=()=>{if(typeof reader.result==='string'){setEvidencia({nombre:f.name,imagen:reader.result});}setLeyendo(false);};
  reader.onerror=()=>{setErrorEnvio('No se pudo leer la imagen.');setLeyendo(false);};reader.readAsDataURL(f);
 }
 useEffect(()=>{const abort=new AbortController();setLoading(true);setError('');void portalCoreGet<Respuesta>('/portal-cliente/soporte',abort.signal).then(r=>{if(!abort.signal.aborted)setDatos(r)}).catch(e=>{if(abort.signal.aborted)return;if(e instanceof ApiError&&e.status===401){navigate('/login',{replace:true});return;}setDatos(null);setError('No fue posible consultar tus solicitudes.');}).finally(()=>{if(!abort.signal.aborted)setLoading(false);});return()=>abort.abort();},[navigate,revision]);
 async function enviar(e:FormEvent){
  e.preventDefault();if(enviando||leyendo)return;
  setErrorEnvio('');setMensaje('');
  if(asunto.trim().length<5||descripcion.trim().length<20){setErrorEnvio('Escribe un asunto de al menos 5 caracteres y una descripción de al menos 20.');return;}
  setEnviando(true);
  try{
   peticion.current??=crypto.randomUUID();
   const r=await portalCorePost<{codigo:string}>('/portal-cliente/soporte',{idVenta:venta?Number(venta):null,idPeticion:peticion.current,categoria,asunto:asunto.trim(),descripcion:descripcion.trim(),evidencia:evidencia?.imagen??null});
   setMensaje('Solicitud registrada: '+r.codigo+'. Puedes consultar su estado más abajo.');
   setAsunto('');setDescripcion('');setVenta('');setEvidencia(null);if(archivoRef.current)archivoRef.current.value='';peticion.current=null;setRevision(v=>v+1);
  }catch(e){if(e instanceof ApiError&&e.status===401){navigate('/login',{replace:true});return;}setErrorEnvio('No se pudo confirmar el registro. Intenta nuevamente sin cambiar los datos.');}
  finally{setEnviando(false);}
 }
 function cambiar(){peticion.current=null;setMensaje('');setErrorEnvio('');}
 return <div className="space-y-6">
  <PageHeader eyebrow="Centro de ayuda" title="Soporte" description="Resuelve tus dudas y reporta cualquier inconveniente con tu portal."/>
  <div className="grid min-w-0 gap-5 xl:grid-cols-[minmax(0,1fr)_minmax(0,1fr)] xl:items-start">
   <Card as="section"><CardHeader title="Preguntas frecuentes" description="Encuentra respuestas rápidas." icon={<HelpCircleIcon className="h-5 w-5"/>}/><div className="divide-y divide-slateux-100 px-4 sm:px-5">{preguntas.map(p=><details key={p.q} className="group py-4"><summary className="flex cursor-pointer list-none items-center justify-between gap-3 text-sm font-semibold text-ink-800">{p.q}<ChevronDownIcon className="h-4 w-4 shrink-0 text-slateux-500 transition-transform group-open:rotate-180"/></summary><p className="mt-3 text-sm leading-relaxed text-slateux-600">{p.a}</p>{p.to&&<Link to={p.to} className="mt-2 inline-block text-xs font-semibold text-ink-700 underline">{p.label}</Link>}</details>)}</div></Card>
   <Card as="section"><CardHeader title="Nueva solicitud de ayuda" description="Cuéntanos qué sucede. Nuestro equipo podrá revisar tu caso." icon={<HeadphonesIcon className="h-5 w-5"/>}/>
    <form onSubmit={enviar} className="space-y-4 p-4 sm:p-5">
     <label className="block text-xs font-semibold text-ink-700">Lote relacionado (opcional)<select className={field} value={venta} disabled={loading||enviando||!datos} onChange={e=>{cambiar();setVenta(e.target.value)}}><option value="">Consulta general</option>{datos?.lotes.map(x=><option key={x.idVenta} value={x.idVenta}>{x.lote.manzana??x.lote.codigoManzana??'Manzana'} · Lote {x.lote.numero}</option>)}</select></label>
     <label className="block text-xs font-semibold text-ink-700">Categoría<select className={field} value={categoria} disabled={enviando} onChange={e=>{cambiar();setCategoria(e.target.value)}}>{Object.entries(temas).map(([k,v])=><option key={k} value={k}>{v}</option>)}</select></label>
     <label className="block text-xs font-semibold text-ink-700">Asunto<input className={field} value={asunto} required minLength={5} maxLength={120} disabled={enviando} placeholder="Ej. No puedo descargar mi contrato" onChange={e=>{cambiar();setAsunto(e.target.value)}}/></label>
     <label className="block text-xs font-semibold text-ink-700">Descripción<textarea className={field+' min-h-28 resize-y'} value={descripcion} required minLength={20} maxLength={2000} disabled={enviando} placeholder="Indica la sección, qué ocurrió y los pasos para reproducirlo." onChange={e=>{cambiar();setDescripcion(e.target.value)}}/><span className="mt-1 block text-right font-normal text-slateux-500">{descripcion.length}/2000</span></label>
     <div className="space-y-2">
      <label className="block text-xs font-semibold text-ink-700">Imagen de evidencia (opcional)</label>
      <div className="rounded-xl border border-dashed border-slateux-300 bg-slateux-50 p-3">
       <label className="flex cursor-pointer items-center gap-3"><ImageIcon className="h-6 w-6 shrink-0 text-brass-600"/><span className="min-w-0 flex-1"><span className="block text-sm font-semibold text-ink-800">{leyendo?'Leyendo imagen…':'Adjuntar captura del problema'}</span><span className="block text-xs text-slateux-500">JPG o PNG · máximo 1 MB</span><input ref={archivoRef} type="file" accept="image/jpeg,image/png" disabled={enviando||leyendo} className="mt-2 block w-full text-xs file:mr-2 file:rounded-md file:border-0 file:bg-ink-800 file:px-3 file:py-2 file:font-semibold file:text-white" onChange={seleccionarImagen}/></span></label>
       {evidencia&&<div className="mt-3 flex items-center gap-3 rounded-lg bg-white p-2"><img src={evidencia.imagen} alt="Vista previa de evidencia" className="h-16 w-20 rounded-md object-contain"/><span className="min-w-0 flex-1 break-all text-xs text-ink-700">{evidencia.nombre}</span><button type="button" aria-label="Quitar imagen" className="rounded-md border p-2 text-slateux-600" disabled={enviando||leyendo} onClick={()=>{setEvidencia(null);if(archivoRef.current)archivoRef.current.value='';cambiar();}}><XIcon className="h-4 w-4"/></button></div>}
      </div>
     </div>
     <p className="text-xs leading-relaxed text-slateux-500">No compartas contraseñas, códigos de verificación ni información bancaria sensible.</p>
     {errorEnvio&&<p role="alert" className="rounded-lg bg-danger-50 p-3 text-xs text-danger-700">{errorEnvio}</p>}
     {mensaje&&<p role="status" className="rounded-lg bg-success-50 p-3 text-sm text-success-700">{mensaje}</p>}
     <Button type="submit" disabled={enviando||leyendo||loading||!datos} loading={enviando} icon={<SendIcon className="h-4 w-4"/>}>Enviar solicitud</Button>
    </form>
   </Card>
  </div>
  <Card as="section"><CardHeader title="Mis solicitudes" description="Consulta el estado y la respuesta del equipo de soporte." icon={<TicketIcon className="h-5 w-5"/>} action={<Button size="sm" variant="secondary" disabled={loading} onClick={()=>setRevision(v=>v+1)}>Actualizar</Button>}/>
   {loading?<p className="p-5 text-sm text-slateux-600">Consultando solicitudes…</p>:error?<p role="alert" className="p-5 text-sm text-danger-700">{error}</p>:!datos?.items.length?<p className="p-8 text-center text-sm text-slateux-600">Aún no has registrado solicitudes.</p>:<div className="space-y-3 p-4 sm:p-5">{datos.items.map(t=><details key={t.id} className="rounded-xl border border-slateux-200 p-4"><summary className="flex cursor-pointer list-none flex-wrap items-center justify-between gap-3"><div className="min-w-0"><p className="text-xs text-slateux-500">{t.codigo} · {formatDate(t.creadoEn)} · {temas[t.categoria]}</p><p className="mt-1 break-words text-sm font-semibold text-ink-800">{t.asunto}</p></div><span className={'rounded-full px-3 py-1 text-xs font-semibold '+(t.estado==='RESUELTO'?'bg-success-50 text-success-700':t.estado==='EN_REVISION'?'bg-sky-50 text-sky-700':'bg-brass-50 text-brass-600')}>{estados[t.estado]}</span></summary><p className="mt-3 whitespace-pre-wrap break-words text-sm text-slateux-600">{t.descripcion}</p>{t.codigoVenta&&<p className="mt-2 text-xs text-slateux-500">Operación: {t.codigoVenta}</p>}{t.tieneEvidencia&&<EvidenciaTicket id={t.id}/>}{t.respuesta&&<div className="mt-3 rounded-lg bg-slateux-50 p-3"><p className="text-xs font-semibold text-ink-800">Respuesta del equipo</p><p className="mt-1 whitespace-pre-wrap break-words text-sm text-slateux-600">{t.respuesta}</p></div>}</details>)}</div>}
  </Card>
 </div>;
}
