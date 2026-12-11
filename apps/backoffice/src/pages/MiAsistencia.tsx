import {useEffect,useRef,useState} from 'react';
import {Link,useLocation,useNavigate} from 'react-router-dom';
import {Clock,MapPin,LogIn,LogOut,RefreshCw,ScanLine} from 'lucide-react';
import {PageHeader} from '../components/ui/PageHeader';
import {Card} from '../components/ui/Card';
import {Button} from '../components/ui/Button';
import {Input} from '../components/ui/Field';
import {coreApi} from '../lib/apiClient';
import {useAuth} from '../contexts/AuthContext';
import {IncidenciasLaboralesPanel} from '../components/advisors/IncidenciasLaboralesPanel';
import {EscanerQrAsistencia} from '../components/advisors/EscanerQrAsistencia';
import {codigoQrAsistencia} from '../utils/qrAsistencia';
import {mostrarHora} from '../utils/horarioAsesores';

import {rutaMarcaciones,useAplicabilidadAsistencia} from '../contexts/AsistenciaContext';
export {rutaMarcaciones} from '../contexts/AsistenciaContext';
export type Gps={lat:number;lon:number;precision:number};
export type Marca={id:number;fecha:string;tipo:'ENTRADA'|'SALIDA';hora:string;sede:string};
type Datos={aplicaAsistencia?:boolean|null;fecha:string;minutos:number|null;entradaProgramada?:number|null;salidaProgramada?:number|null;pausaProgramada?:number|null;sedesAutorizadas?:string[];marcaciones:Marca[]};
export const horaLima=(s:string)=>new Date(s).toLocaleTimeString('es-PE',{timeZone:'America/Lima',hour:'2-digit',minute:'2-digit',second:'2-digit',hour12:true});
export const diaLima=()=>new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).format(new Date());
export type OpcionesGps={maxPrecision?:number;signal?:AbortSignal;onReading?:(p:Gps)=>void};
export function gps({maxPrecision=80,signal,onReading}:OpcionesGps={}):Promise<Gps>{
 return new Promise((resolve,reject)=>{
  if(!window.isSecureContext||!navigator.geolocation){reject(new Error('La ubicación requiere HTTPS y un dispositivo compatible.'));return;}
  if(signal?.aborted){reject(new Error('Captura cancelada.'));return;}
  const geo=navigator.geolocation;let mejor:Gps|undefined,watch:number|undefined,timer:number|undefined,fin=false;
  function limpiar(){if(watch!==undefined)geo.clearWatch(watch);if(timer!==undefined)window.clearTimeout(timer);signal?.removeEventListener('abort',cancelar);}
  function terminar(error?:Error,p?:Gps){if(fin)return;fin=true;limpiar();if(error)reject(error);else if(p)resolve(p);}
  function cancelar(){terminar(new Error('Captura cancelada.'));}
  function agotar(){terminar(new Error(mejor?'Precisión insuficiente (±'+Math.round(mejor.precision)+' m; máximo '+maxPrecision+' m).':'No se pudo obtener una ubicación precisa. Verifica los permisos y activa la ubicación del dispositivo.'));}
  signal?.addEventListener('abort',cancelar,{once:true});
  timer=window.setTimeout(agotar,12000);
  try{watch=geo.watchPosition(p=>{
    if(fin)return;const {latitude,longitude,accuracy}=p.coords;
    if(!Number.isFinite(latitude)||!Number.isFinite(longitude)||!Number.isFinite(accuracy)||accuracy<0||Math.abs(latitude)>90||Math.abs(longitude)>180)return;
    const pos={lat:latitude,lon:longitude,precision:Math.max(1,accuracy)};
    if(!mejor||pos.precision<mejor.precision){mejor=pos;onReading?.(pos);}
    if(pos.precision<=maxPrecision)terminar(undefined,pos);
   },e=>{if(e.code===1)terminar(new Error('Permiso de ubicación denegado. Activa la localización del dispositivo y permite el acceso al sitio en tu navegador.'));},{enableHighAccuracy:true,maximumAge:0,timeout:12000});
   if(fin&&watch!==undefined)geo.clearWatch(watch);
  }catch(e){terminar(e instanceof Error?e:new Error('No se pudo iniciar la captura GPS.'));}
 });
}
const horaProgramada=mostrarHora;
export function MiAsistencia(){
 const loc=useLocation(),navigate=useNavigate();
 const {can}=useAuth();
 const aplicabilidad=useAplicabilidadAsistencia();
 const [datos,setDatos]=useState<Datos|null>(null),[codigo,setCodigo]=useState(''),[error,setError]=useState(''),[mensaje,setMensaje]=useState(''),[busy,setBusy]=useState(false),[rev,setRev]=useState(0);
 useEffect(()=>{const qr=new URLSearchParams(loc.hash.slice(1)).get('qr');if(qr&&/^[a-f0-9]{64}$/.test(qr)){setCodigo(qr);navigate(loc.pathname,{replace:true});}},[loc.hash,loc.pathname,navigate]);
 useEffect(()=>{const a=new AbortController();setDatos(null);setError('');void coreApi.get<Datos>(rutaMarcaciones+'/mias',{cache:'no-store',signal:a.signal}).then(x=>{if(!a.signal.aborted)setDatos(x);}).catch(e=>{if(!a.signal.aborted)setError(e instanceof Error?e.message:'No se pudo consultar la asistencia.');});return()=>a.abort();},[rev]);
 const marcas=datos?.marcaciones.filter(m=>m.fecha===datos.fecha)??[],entrada=marcas.find(m=>m.tipo==='ENTRADA'),salida=marcas.find(m=>m.tipo==='SALIDA');
 const tipo=entrada?'SALIDA':'ENTRADA';
 const [escaneando,setEscaneando]=useState(false);
 const [gpsEstado,setGpsEstado]=useState<'pendiente'|'consultando'|'listo'|'error'>('pendiente');
 const [gpsMensaje,setGpsMensaje]=useState('');
 const captura=useRef<AbortController|null>(null);
 useEffect(()=>()=>captura.current?.abort(),[]);
 async function verificarUbicacion(){
  if(captura.current||busy||datos?.aplicaAsistencia!==true||aplicabilidad==='exento')return;
  const a=new AbortController();captura.current=a;setGpsEstado('consultando');setGpsMensaje('Buscando una ubicación precisa…');setError('');
  try{const pos=await gps({signal:a.signal,onReading:p=>setGpsMensaje('Precisión actual: ±'+Math.round(p.precision)+' m. Buscando una mejor lectura…')});if(!a.signal.aborted){setGpsEstado('listo');setGpsMensaje('Ubicación disponible (±'+Math.round(pos.precision)+' m). Escanea un QR nuevo y confirma.');}}
  catch(e){if(!a.signal.aborted){setGpsEstado('error');setGpsMensaje(e instanceof Error?e.message:'No se pudo obtener la ubicación.');}}
  finally{if(captura.current===a)captura.current=null;}
 }
 const codigoValido=codigoQrAsistencia(codigo,window.location.origin);
 async function marcar(){
  if(!datos||busy||captura.current||salida||!codigoValido||!datos.minutos||datos.aplicaAsistencia!==true||aplicabilidad==='exento')return;
  const a=new AbortController();captura.current=a;setBusy(true);setError('');setMensaje('');setGpsEstado('consultando');setGpsMensaje('Verificando ubicación para registrar la marcación…');
  let ubicacionObtenida=false;
  try{
   const pos=await gps({signal:a.signal,onReading:p=>setGpsMensaje('Precisión actual: ±'+Math.round(p.precision)+' m. Verificando ubicación…')});
   if(a.signal.aborted)return;
   ubicacionObtenida=true;setGpsEstado('listo');setGpsMensaje('Ubicación obtenida. Validando código y sede en el servidor…');
   const r=await coreApi.post<Marca>(rutaMarcaciones+'/marcar',{codigo:codigoValido,tipo,...pos},{signal:a.signal});
   if(a.signal.aborted)return;
   setMensaje((r.tipo==='ENTRADA'?'Entrada':'Salida')+' registrada a las '+horaLima(r.hora)+'.');setGpsEstado('pendiente');setGpsMensaje('');setCodigo('');setRev(x=>x+1);
  }catch(e){
   if(a.signal.aborted)return;
   setCodigo('');
   if(!ubicacionObtenida){setGpsEstado('error');setGpsMensaje(e instanceof Error?e.message:'No se pudo obtener la ubicación.');}
   else{setGpsEstado('listo');setGpsMensaje('Ubicación disponible. Escanea un QR nuevo para reintentar.');setError(e instanceof Error?e.message:'No se pudo marcar. Escanea un QR vigente.');}
  }finally{if(captura.current===a)captura.current=null;if(!a.signal.aborted)setBusy(false);}
 }
 if(aplicabilidad==='exento'||datos?.aplicaAsistencia===false)return <Card className="mx-auto max-w-lg p-6 text-center"><h1 className="text-lg font-semibold text-brand-900">No te corresponde marcar asistencia</h1><p className="mt-2 text-sm text-brand-600">Tu condición económica vigente no requiere control de jornada ni marcaciones de entrada o salida.</p><Link className="mt-4 inline-block font-medium underline" to="/">Volver al inicio</Link></Card>;
 return <div className="space-y-4"><PageHeader title="Marcar asistencia" description="Registro presencial de entrada y salida según tu jornada laboral."/><div className={can('hr.attendance_self')&&datos?.aplicaAsistencia===true?'grid items-start gap-4 lg:grid-cols-[minmax(0,1fr)_minmax(0,1fr)]':'max-w-3xl mx-auto space-y-4'}><section aria-label="Marcación de asistencia" className="min-w-0 space-y-4"><Card className="p-4 sm:p-5">
 <div className="flex items-center justify-between gap-2"><h2 className="flex items-center gap-2 font-semibold"><Clock className="h-5 w-5"/>Mi jornada · {datos?.fecha??diaLima()}</h2><Button icon={RefreshCw} size="sm" disabled={busy} onClick={()=>setRev(x=>x+1)}>Actualizar</Button></div>
 {error&&<p role="alert" className="mt-3 rounded-lg bg-rose-50 p-3 text-sm text-rose-800">{error}</p>}{mensaje&&<p role="status" className="mt-3 rounded-lg bg-emerald-50 p-3 text-sm text-emerald-800">{mensaje}</p>}
 {datos&&<><div className="mt-4 rounded-xl bg-brand-900 p-4 text-white"><p className="text-sm text-brand-200">Duración programada</p><p className="mt-1 text-2xl font-semibold">{datos.minutos==null?'Jornada no configurada':datos.minutos===0?'Día de descanso':Math.floor(datos.minutos/60)+' h'+(datos.minutos%60?' '+datos.minutos%60+' min':'')}</p></div>
 {(datos.entradaProgramada!=null&&datos.entradaProgramada>=0)&&<div className="mt-3 rounded-lg border border-brand-100 bg-brand-50 p-3 text-sm"><p className="text-xs text-brand-600">Horario programado</p><p className="font-semibold">{horaProgramada(datos.entradaProgramada)} – {horaProgramada(datos.salidaProgramada)}</p>{!!datos.pausaProgramada&&<p className="text-xs text-brand-600">Descanso no laborado: {datos.pausaProgramada} min</p>}</div>}
 {datos.sedesAutorizadas&&<div className="mt-3 rounded-lg border border-brand-100 p-3 text-sm"><p className="text-xs text-brand-600">Sedes autorizadas</p><p>{datos.sedesAutorizadas.length?datos.sedesAutorizadas.join(' · '):'No tienes una sede activa autorizada. Contacta a Gerencia.'}</p></div>}
 <div className="mt-3 grid grid-cols-2 gap-2">{[['Entrada',entrada],['Salida',salida]].map(([k,v])=><div key={String(k)} className="rounded-lg border border-brand-100 p-3"><p className="text-xs text-brand-500">{String(k)}</p><p className="font-semibold">{v&&typeof v==='object'?horaLima(v.hora):'—'}</p></div>)}</div>
 {salida?<p className="mt-4 text-sm font-semibold text-emerald-700">Jornada marcada. RRHH revisará las incidencias si corresponde.</p>:!datos.minutos?<p className="mt-4 text-sm text-amber-800">{datos.minutos===0?'Hoy es día de descanso.':'No tienes una jornada vigente para hoy. RRHH debe verificar tu condición laboral y configurar tu horario antes de que puedas marcar.'}</p>:<div className="mt-4 space-y-3"><p className="flex items-start gap-2 text-sm text-brand-700"><MapPin className="h-5 w-5 shrink-0"/>Verifica primero que tu ubicación esté disponible. Después escanea el QR de la sede (vence en 30 segundos) y confirma la marcación.</p><div className="rounded-xl border border-brand-100 bg-brand-50 p-3 space-y-2"><div className="flex items-center justify-between gap-2"><p className="text-sm font-semibold text-brand-900">1. Verificar ubicación</p><span className={'text-xs font-medium '+(gpsEstado==='listo'?'text-emerald-700':gpsEstado==='error'?'text-rose-700':'text-brand-600')}>{gpsEstado==='listo'?'Disponible':gpsEstado==='error'?'Revisar permisos':gpsEstado==='consultando'?'Consultando…':'Pendiente'}</span></div><Button className="w-full" icon={MapPin} disabled={busy||gpsEstado==='consultando'||datos.aplicaAsistencia!==true} onClick={()=>void verificarUbicacion()}>{gpsEstado==='error'?'Reintentar ubicación':gpsEstado==='listo'?'Volver a verificar ubicación':gpsEstado==='consultando'?'Buscando ubicación…':'Verificar ubicación'}</Button>{gpsMensaje&&<p role={gpsEstado==='error'?'alert':'status'} className={'text-xs '+(gpsEstado==='error'?'text-rose-800':'text-brand-700')}>{gpsMensaje}</p>}{gpsEstado==='error'&&<div className="rounded-lg bg-white p-3 text-xs text-brand-700 space-y-2"><p className="font-semibold">Cómo habilitar la ubicación</p><p><strong>iPhone:</strong> Ajustes → Privacidad y seguridad → Localización → Chrome o Safari (Sitios web de Safari) → Al usar la app; activa Ubicación exacta.</p><p><strong>Android:</strong> Ajustes → Ubicación; en permisos de la app del navegador permite la ubicación precisa. En el sitio, permite el acceso a la ubicación.</p><p>Regresa aquí, pulsa Reintentar ubicación y escanea un QR nuevo. Si el problema continúa, prueba otro navegador compatible.</p></div>}<p className="text-xs text-brand-500">Esta comprobación no registra asistencia ni envía coordenadas. Se toma una lectura nueva al confirmar.</p></div><p className="text-sm font-semibold text-brand-900">2. Escanear QR vigente</p><Button className="w-full" icon={ScanLine} disabled={busy||gpsEstado==='consultando'||datos.aplicaAsistencia!==true} onClick={()=>{setCodigo('');setError('');setEscaneando(true)}}>Escanear QR con cámara</Button>{escaneando&&<EscanerQrAsistencia onClose={()=>setEscaneando(false)} onCodigo={token=>{setCodigo(token);setEscaneando(false);setError('')}}/>}<label className="block text-xs font-medium">Código temporal (también admite pegado)<Input className="mt-1" autoComplete="off" spellCheck={false} value={codigo} disabled={busy||gpsEstado==='consultando'} onChange={e=>setCodigo(e.target.value.trim())} placeholder="Escanea el QR o pega el código"/></label>{codigoValido&&<p role="status" className="text-sm font-medium text-emerald-700">Código listo. Confirma la marcación antes de que venza.</p>}<Button className="w-full" variant="primary" icon={tipo==='ENTRADA'?LogIn:LogOut} disabled={busy||gpsEstado==='consultando'||!codigoValido||datos.aplicaAsistencia!==true} onClick={()=>void marcar()}>{busy?'Verificando ubicación…':tipo==='ENTRADA'?'Marcar entrada':'Marcar salida'}</Button></div>}
 <p className="mt-4 text-xs text-brand-500">Se guarda hora del servidor, sede, distancia y precisión. No se registra tu ubicación continuamente ni se aplican descuentos por errores de marcación.</p></>}
 </Card>{datos&&<Card className="p-4 sm:p-5"><h2 className="font-semibold">Mis marcaciones · últimos 30 días</h2><div className="mt-3 max-h-64 overflow-y-auto divide-y divide-brand-100">{datos.marcaciones.map(m=><div key={m.id} className="flex flex-wrap justify-between gap-2 py-3 text-sm"><span>{m.fecha} · {m.tipo==='ENTRADA'?'Entrada':'Salida'}<span className="block text-xs text-brand-500">{m.sede}</span></span><span className="font-medium">{horaLima(m.hora)}</span></div>)}{!datos.marcaciones.length&&<p className="text-sm text-brand-500">Sin marcaciones registradas.</p>}</div></Card>}</section>{can('hr.attendance_self')&&datos?.aplicaAsistencia===true&&<section aria-label="Mis incidencias" className="min-w-0"><IncidenciasLaboralesPanel propio/></section>}</div></div>;
}
