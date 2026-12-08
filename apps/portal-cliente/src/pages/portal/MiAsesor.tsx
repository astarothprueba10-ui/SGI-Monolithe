import {useEffect,useState} from 'react';
import {Link,useNavigate} from 'react-router-dom';
import {CheckCircle2Icon,LandPlotIcon,MailIcon,MessageCircleIcon,UserRoundIcon} from 'lucide-react';
import {PageHeader} from '../../components/portal/PageHeader';
import {Card} from '../../components/ui/Card';
import {Button} from '../../components/ui/Button';
import {portalCoreGet} from '../../lib/portalCoreApi';
import {ApiError} from '../../lib/apiClient';
import type {PortalLoteDetalle} from '../../types/portal-lotes-contratos';

type Asesor={nombre:string;telefono:string|null;correo:string|null;foto:string|null;descripcion:string|null};
type Operacion={idVenta:number;codigoVenta:string;lote:PortalLoteDetalle;proyecto:string;asesor:Asesor|null};
function whatsapp(t:string|null) {
 if(!t)return null;
 const limpio=t.trim().replace(/[\s().-]/g,'');
 if(/^9\d{8}$/.test(limpio))return '51'+limpio;
 if(/^519\d{8}$/.test(limpio))return limpio;
 if(/^\+[1-9]\d{7,14}$/.test(limpio))return limpio.slice(1);
 return null;
}
function Foto({a}:{a:Asesor}){
 const [fallo,setFallo]=useState(false);
 const iniciales=a.nombre.trim().split(/\s+/).slice(0,2).map(x=>x[0]).join('').toUpperCase();
 return <div className="flex h-28 w-28 shrink-0 items-center justify-center overflow-hidden rounded-2xl border-4 border-white bg-brass-50 text-3xl font-bold text-brass-600 shadow-md">{a.foto&&!fallo?<img src={a.foto} alt={'Fotografía de '+a.nombre} className="h-full w-full object-cover" onError={()=>setFallo(true)}/>:iniciales||<UserRoundIcon/>}</div>;
}
export function MiAsesor(){
 const navigate=useNavigate();
 const [items,setItems]=useState<Operacion[]>([]);
 const [venta,setVenta]=useState<number|null>(null);
 const [loading,setLoading]=useState(true);
 const [error,setError]=useState<string|null>(null);
 const [revision,setRevision]=useState(0);
 useEffect(()=>{
  const abort=new AbortController();setLoading(true);setError(null);
  void portalCoreGet<{items:Operacion[]}>('/portal-cliente/asesores',abort.signal).then(r=>{if(!abort.signal.aborted)setItems(r.items);}).catch(e=>{if(abort.signal.aborted)return;setItems([]);if(e instanceof ApiError&&e.status===401){navigate('/login',{replace:true});return;}setError('No pudimos consultar tu asesor. Intenta nuevamente.');}).finally(()=>{if(!abort.signal.aborted)setLoading(false);});
  return ()=>abort.abort();
 },[navigate,revision]);
 const actual=items.find(x=>x.idVenta===venta)??items[0];
 const a=actual?.asesor;
 const telefono=whatsapp(a?.telefono??null);
 const correo=a?.correo&&/^[^\s@?&#]+@[^\s@?&#]+\.[^\s@?&#]+$/.test(a.correo)?a.correo:null;
 return <div className="space-y-6">
  <PageHeader eyebrow="Acompañamiento comercial" title="Mi asesor" description="Conoce a la persona que te acompaña en tu compra inmobiliaria."/>
  {loading?<Card className="p-6"><p role="status" className="text-sm text-slateux-600">Consultando tu asesor asignado…</p></Card>:error?<Card className="p-6"><p role="alert" className="text-sm text-danger-700">{error}</p><Button className="mt-3" variant="secondary" onClick={()=>setRevision(v=>v+1)}>Reintentar</Button></Card>:<>
   {items.length>0&&<div className="space-y-2"><p className="text-xs font-semibold text-ink-700">Selecciona tu lote</p><div role="group" aria-label="Seleccionar lote" className="grid gap-2 sm:flex sm:flex-wrap">
    {items.map(x=><button key={x.idVenta} type="button" aria-pressed={actual?.idVenta===x.idVenta} onClick={()=>setVenta(x.idVenta)} className={'inline-flex items-center gap-3 rounded-xl border px-4 py-3 text-left text-sm font-semibold transition-colors '+(actual?.idVenta===x.idVenta?'border-ink-800 bg-ink-800 text-white':'border-slateux-200 bg-white text-ink-700 hover:border-brass-400')}><LandPlotIcon className="h-5 w-5 shrink-0 text-brass-500"/><span>{x.lote.manzana??x.lote.codigoManzana??'Manzana'} · Lote {x.lote.numero}</span>{actual?.idVenta===x.idVenta&&<CheckCircle2Icon className="h-4 w-4 text-brass-400"/>}</button>)}
   </div></div>}
   {a&&actual?<Card as="section" className="overflow-hidden">
    <div className="h-20 bg-ink-800 sm:h-24"/>
    <div className="relative px-5 pb-6 sm:px-8 sm:pb-8">
     <div className="flex flex-col items-start gap-4 sm:flex-row"><div className="-mt-12 shrink-0"><Foto key={a.nombre+'-'+a.foto?.length} a={a}/></div><div className="min-w-0 pt-4 sm:pt-5"><p className="text-xs font-semibold uppercase tracking-wide text-brass-600">Asesor comercial</p><h2 className="mt-1 break-words text-2xl font-bold text-ink-800">{a.nombre}</h2><p className="mt-1 text-xs text-slateux-600">{actual.proyecto} · {actual.codigoVenta}</p></div></div>
     <p className="mt-5 max-w-2xl whitespace-pre-wrap break-words text-sm leading-relaxed text-slateux-600">{a.descripcion??'Tu asesor comercial puede orientarte sobre tu lote, tu operación y los siguientes pasos de tu compra.'}</p>
     <div className="mt-6 grid gap-3 sm:grid-cols-2">
      <div className="flex items-start gap-3 rounded-xl border border-slateux-200 p-4"><MessageCircleIcon className="h-5 w-5 shrink-0 text-success-700"/><div className="min-w-0"><p className="text-xs font-medium text-slateux-500">WhatsApp / teléfono</p>{telefono?<a className="mt-1 block break-words font-semibold text-ink-800 hover:underline" href={'https://wa.me/'+telefono} target="_blank" rel="noopener noreferrer">{a.telefono}</a>:<p className="mt-1 text-sm text-slateux-600">{a.telefono??'No registrado'}</p>}{telefono&&<a href={'https://wa.me/'+telefono} target="_blank" rel="noopener noreferrer" className="mt-3 inline-flex rounded-lg bg-success-50 px-3 py-2 text-xs font-semibold text-success-700">Abrir WhatsApp</a>}</div></div>
      <div className="flex items-start gap-3 rounded-xl border border-slateux-200 p-4"><MailIcon className="h-5 w-5 shrink-0 text-brass-600"/><div className="min-w-0"><p className="text-xs font-medium text-slateux-500">Correo de contacto</p>{correo?<a href={'mailto:'+correo} className="mt-1 block break-all font-semibold text-ink-800 hover:underline">{correo}</a>:<p className="mt-1 text-sm text-slateux-600">No registrado</p>}</div></div>
     </div>
    </div>
   </Card>:<Card className="p-8 text-center"><UserRoundIcon className="mx-auto h-9 w-9 text-slateux-400"/><h2 className="mt-3 font-semibold text-ink-800">No hay un asesor activo disponible</h2><p className="mt-2 text-sm text-slateux-600">Si necesitas orientación, envía una solicitud a través de <Link to="/portal/soporte" className="font-semibold text-ink-800 underline">Soporte</Link>.</p></Card>}
  </>}
 </div>;
}
