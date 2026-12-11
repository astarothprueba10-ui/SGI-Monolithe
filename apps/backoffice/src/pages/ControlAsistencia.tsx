import {useEffect,useMemo,useState} from 'react';
import {Link,useSearchParams} from 'react-router-dom';
import {QrCode,RefreshCw,Building2,Monitor,ShieldCheck,Settings,Maximize2,Minimize2} from 'lucide-react';
import {PageHeader} from '../components/ui/PageHeader';
import {Card} from '../components/ui/Card';
import {Button} from '../components/ui/Button';
import {Select} from '../components/ui/Field';
import {coreApi} from '../lib/apiClient';
import {useAuth} from '../contexts/AuthContext';
import {diaLima,rutaMarcaciones} from './MiAsistencia';
import {credencialTerminal} from '../utils/terminalAsistencia';
import {Tabs} from '../components/ui/Tabs';
import {WorkerSedesPanel} from '../components/Workers/WorkerSedesPanel';
import {IncidenciasLaboralesPanel} from '../components/advisors/IncidenciasLaboralesPanel';
import {AsistenciaAsesoresPanel} from '../components/advisors/AsistenciaAsesoresPanel';
import {puedeGestionarHorarios} from '../utils/asistenciaNavigation';
import type {Terminal} from '../components/advisors/TerminalesAsistencia';
import qrcode from '../vendor/qrcode-generator';

type Sede={id:number;nombre:string;radio:number;precision_max:number;activa:boolean};
type Qr={codigo:string;vence:string;sede:string};
function ImagenQr({codigo}:{codigo:string}){
 const matrix=useMemo(()=>{const qr=qrcode(0,'M');qr.addData(window.location.origin+'/mi-asistencia#qr='+codigo,'Byte');qr.make();const n=qr.getModuleCount(),p:string[]=[];for(let y=0;y<n;y++)for(let x=0;x<n;x++)if(qr.isDark(y,x))p.push('M'+(x+4)+' '+(y+4)+'h1v1h-1z');return {n:n+8,p:p.join('')};},[codigo]);
 return <svg role="img" aria-label="QR temporal de asistencia" viewBox={'0 0 '+matrix.n+' '+matrix.n} className="mx-auto aspect-square h-auto w-full max-w-[340px] max-w-full rounded-lg border border-brand-100 bg-white"><rect width={matrix.n} height={matrix.n} fill="white"/><path d={matrix.p} fill="#111827"/></svg>;
}

export function ControlAsistencia(){
 const {can,user}=useAuth();
 const [params,setParams]=useSearchParams();
 const horarios=puedeGestionarHorarios(user.roles,can('advisors.labor_configure'));
 const solicitado=params.get('tab');
 const tab=horarios&&(solicitado==='horarios'||solicitado==='incidencias'||solicitado==='sedes')?solicitado:'control';
 return <div className="space-y-4">
  <PageHeader title="Control de asistencia" description="Emisión del QR presencial y gestión de jornadas e incidencias del personal."/>
  {horarios&&<Tabs active={tab} onChange={id=>{if(id==='horarios'||id==='incidencias'||id==='sedes'||id==='control')setParams(id==='control'?{}:{tab:id},{replace:true});}} items={[{id:'control',label:'Control de asistencia'},{id:'horarios',label:'Horarios y asistencia'},{id:'incidencias',label:'Incidencias laborales'},{id:'sedes',label:'Sedes del personal'}]}/>}
  {tab==='horarios'&&horarios?<AsistenciaAsesoresPanel/>:tab==='incidencias'&&horarios?<IncidenciasLaboralesPanel permitePolitica={can('advisors.commercial_configure')&&user.roles.includes('Gerencia')}/>:tab==='sedes'&&horarios?<WorkerSedesPanel canEdit={can('advisors.commercial_configure')&&user.roles.includes('Gerencia')}/>:<PantallaQrAsistencia configuracion={horarios}/>}
 </div>;
}

function PantallaQrAsistencia({configuracion}:{configuracion:boolean}){
 const [sedes,setSedes]=useState<Sede[]>([]),[terminales,setTerminales]=useState<Terminal[]>([]),[sede,setSede]=useState(''),[terminalId,setTerminalId]=useState(''),[cargando,setCargando]=useState(true),[rev,setRev]=useState(0),[error,setError]=useState(''),[activo,setActivo]=useState(false),[qr,setQr]=useState<Qr|null>(null),[ahora,setAhora]=useState(Date.now),[ampliado,setAmpliado]=useState(false);
 useEffect(()=>{
  const abort=new AbortController();setCargando(true);setError('');
  void Promise.all([coreApi.get<{sedes:Sede[]}>(rutaMarcaciones+'/control?fecha='+diaLima(),{cache:'no-store',signal:abort.signal}),coreApi.get<{terminales:Terminal[]}>(rutaMarcaciones+'/terminales',{cache:'no-store',signal:abort.signal})]).then(([a,b])=>{
   if(abort.signal.aborted)return;
   const s=a.sedes.filter(x=>x.activa),t=b.terminales.filter(x=>x.activo&&!!credencialTerminal(x.id)&&s.some(y=>y.id===x.idSede));
   setSedes(s);setTerminales(t);
   setSede(prev=>{if(s.some(x=>String(x.id)===prev))return prev;const autorizadas=[...new Set(t.map(x=>x.idSede))];return autorizadas.length===1?String(autorizadas[0]):s.length===1?String(s[0].id):'';});
   setCargando(false);
  }).catch(e=>{if(!abort.signal.aborted){setSedes([]);setTerminales([]);setTerminalId('');setCargando(false);setError(e instanceof Error?e.message:'No fue posible consultar las sedes y terminales.');}});
  return()=>abort.abort();
 },[rev]);
 const disponibles=useMemo(()=>terminales.filter(t=>String(t.idSede)===sede&&!!credencialTerminal(t.id)),[terminales,sede]);
 useEffect(()=>{if(!activo)setTerminalId(prev=>disponibles.some(t=>String(t.id)===prev)?prev:disponibles.length===1?String(disponibles[0].id):'');},[disponibles,activo]);
 const oficina=sedes.find(s=>String(s.id)===sede),terminal=disponibles.find(t=>String(t.id)===terminalId);
 const listo=!cargando&&!!oficina&&!!terminal;
 useEffect(()=>{
  if(!activo||!terminalId||!sede)return;
  const abort=new AbortController();let timer:number|undefined;setQr(null);
  async function renovar(){
   try{
    const credencial=credencialTerminal(Number(terminalId));
    if(!credencial)throw new Error('Este navegador ya no tiene la credencial del terminal. Actualiza la información.');
    const inicio=Date.now();
    const r=await coreApi.post<Qr>(rutaMarcaciones+'/qr-terminal',{idTerminal:Number(terminalId),credencial},{signal:abort.signal});
    if(abort.signal.aborted)return;
    setQr({...r,vence:new Date(inicio+30000).toISOString()});setAhora(Date.now());
    timer=window.setTimeout(()=>void renovar(),Math.max(1000,inicio+25000-Date.now()));
   }catch(e){if(!abort.signal.aborted){setQr(null);setActivo(false);setAmpliado(false);setError(e instanceof Error?e.message:'No se pudo emitir el QR.');}}
  }
  void renovar();const tick=window.setInterval(()=>setAhora(Date.now()),1000);
  return()=>{abort.abort();window.clearInterval(tick);if(timer!==undefined)window.clearTimeout(timer);};
 },[activo,terminalId,sede]);
 useEffect(()=>{if(!ampliado)return;const salir=(e:KeyboardEvent)=>{if(e.key==='Escape')setAmpliado(false);};window.addEventListener('keydown',salir);return()=>window.removeEventListener('keydown',salir);},[ampliado]);
 const segundos=qr?Math.max(0,Math.ceil((Date.parse(qr.vence)-ahora)/1000)):0;
 const iniciar=()=>{if(activo){setActivo(false);setQr(null);setAmpliado(false);return;}if(!listo)return;setError('');setQr(null);setActivo(true);};
 return <div className="space-y-4">
  <div className="flex flex-wrap justify-end gap-2"><Button icon={RefreshCw} disabled={activo||cargando} onClick={()=>setRev(v=>v+1)}>Actualizar</Button>{configuracion&&<Link to="/control-asistencia?tab=horarios" onClick={()=>{setActivo(false);setQr(null);setAmpliado(false);}} className="inline-flex items-center gap-2 rounded-md border border-brand-200 bg-white px-3 py-2 text-sm font-medium text-brand-800"><Settings className="h-4 w-4"/>Configuración de asistencia</Link>}</div>
  {error&&<p role="alert" className="rounded-lg border border-rose-200 bg-rose-50 p-3 text-sm text-rose-800">{error}</p>}
  <Card className="overflow-hidden p-0">
   <header className="flex flex-wrap items-center justify-between gap-3 border-b-4 border-accent-400 bg-brand-900 p-5 text-white"><div className="flex items-center gap-3"><span className="rounded-xl bg-accent-400 p-3 text-brand-950"><QrCode className="h-6 w-6"/></span><div><p className="text-xs font-semibold uppercase tracking-widest text-accent-300">Control presencial</p><h2 className="text-lg font-semibold">Pantalla QR de asistencia</h2></div></div><span className="rounded-full bg-accent-100 px-3 py-1 text-xs font-semibold text-brand-900">{activo?'Emisión activa':listo?'Listo para emitir':'Pendiente de selección'}</span></header>
   <div className="grid gap-4 p-4 lg:grid-cols-[minmax(0,1fr)_minmax(0,1.2fr)] sm:p-6">
    <div className="space-y-4">
     <label className="block text-xs font-medium text-brand-700"><span className="flex items-center gap-2"><Building2 className="h-4 w-4"/>Sede</span><Select aria-label="Sede" className="mt-1" value={sede} disabled={activo||cargando} onChange={e=>{setSede(e.target.value);setTerminalId('');setError('');}}><option value="">Selecciona una sede</option>{sedes.map(s=><option value={s.id} key={s.id}>{s.nombre}</option>)}</Select></label>
     <label className="block text-xs font-medium text-brand-700"><span className="flex items-center gap-2"><Monitor className="h-4 w-4"/>Terminal autorizado</span><Select aria-label="Terminal autorizado" className="mt-1" value={terminalId} disabled={activo||cargando||!disponibles.length} onChange={e=>{setTerminalId(e.target.value);setError('');}}><option value="">Selecciona un terminal</option>{disponibles.map(t=><option value={t.id} key={t.id}>{t.nombre}</option>)}</Select></label>
     {oficina&&<div className="rounded-xl bg-brand-50 p-3 text-sm"><p className="font-semibold text-brand-900">{oficina.nombre}</p><p className="mt-1 text-xs text-brand-600">Radio de marcación: {oficina.radio} m · precisión máxima: {oficina.precision_max} m</p></div>}
     <Button className="w-full" icon={QrCode} variant={activo?'danger':'primary'} disabled={!activo&&!listo} onClick={iniciar}>{activo?'Detener pantalla QR':'Iniciar pantalla QR'}</Button>
     {!activo&&<p role="status" className="text-xs text-brand-600">{cargando?'Consultando sedes…':!oficina?'Selecciona una sede activa.':!disponibles.length?'Este navegador no está autorizado para esta sede en el dominio actual. Si lo autorizaste en localhost u otro dominio, solicita a Gerencia una nueva autorización.':!terminal?'Selecciona uno de los terminales autorizados.':'Mantén esta pantalla abierta en la oficina. El QR se renueva automáticamente.'}</p>}
     <div className="flex items-start gap-2 rounded-lg border border-accent-300 bg-accent-100/60 p-3 text-xs text-brand-900"><ShieldCheck className="h-5 w-5 shrink-0 text-accent-600"/><p>El GPS se solicita únicamente al trabajador. La emisión requiere una sesión administrativa vigente y un terminal autorizado; se detiene al cerrar o expirar la sesión.</p></div>
     {/^(localhost|127\.0\.0\.1)$/.test(window.location.hostname)&&<p className="rounded-lg bg-accent-100 p-3 text-xs text-brand-900">Estás en localhost. Para escanear desde otro teléfono, abre el Backoffice desde una dirección HTTPS privada accesible para ambos dispositivos.</p>}
    </div>
    <div className={(ampliado?'fixed inset-0 z-50 overflow-auto ':'relative min-h-72 rounded-xl ')+'flex flex-col items-center justify-center bg-brand-900 p-5 text-center text-white'}>
     {activo&&<button type="button" onClick={()=>setAmpliado(v=>!v)} className="absolute right-4 top-4 rounded-lg border border-brand-500 p-2 text-accent-300 hover:bg-brand-800" aria-label={ampliado?'Salir de pantalla ampliada':'Ampliar pantalla QR'}>{ampliado?<Minimize2 className="h-5 w-5"/>:<Maximize2 className="h-5 w-5"/>}</button>}
     {activo&&qr&&segundos>0?<><p className="mb-3 text-lg font-semibold text-accent-300">{qr.sede}</p><ImagenQr codigo={qr.codigo}/><p className="mt-3 rounded-full bg-accent-100 px-3 py-1 text-sm font-semibold text-brand-900">Vence en {segundos} s</p><p className="mt-2 text-xs text-brand-200">Inicia sesión como trabajador en el teléfono y escanea desde su cámara.</p></>:<><QrCode className="h-16 w-16 text-accent-300"/><p className="mt-3 font-semibold">{activo?'Preparando QR…':'QR aún no iniciado'}</p><p className="mt-1 text-xs text-brand-200">{activo?'Autorizando emisión del terminal.':'Se mostrará aquí cuando inicies la emisión.'}</p></>}
     {ampliado&&<Button className="mt-4" onClick={iniciar} variant="danger">Detener emisión</Button>}
    </div>
   </div>
  </Card>
 </div>;
}
