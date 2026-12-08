import {useEffect,useRef,useState} from 'react';
import {Eye,FileText,Globe,Lock} from 'lucide-react';
import {toast} from 'sonner';
import {coreApi} from '../../lib/apiClient';
import {crmBackend} from '../../services/crmBackend';
type Archivo={tipo:'CONTRATO'|'ANEXO';id:number;nombre:string;version:number;vigente:boolean;publicado:boolean;fechaPublicacion:string|null;puedePublicar:boolean};
type Respuesta={puedeGestionar:boolean;contratoFirmado:boolean;items:Archivo[]};
export function PublicacionPortalPanel({idContrato,onUpdated}:{idContrato:number;onUpdated?:()=>void}){
 const [datos,setDatos]=useState<Respuesta|null>(null),[error,setError]=useState(''),[revision,setRevision]=useState(0);
 const [elegido,setElegido]=useState<Archivo|null>(null),[motivo,setMotivo]=useState(''),[revisado,setRevisado]=useState(false),[ocupado,setOcupado]=useState(false),[lectura,setLectura]=useState(false);
 const bloqueo=useRef(false);
 const ruta='/crm/contratos/'+idContrato+'/publicacion-portal';
 useEffect(()=>{let vivo=true;setDatos(null);setError('');setElegido(null);setMotivo('');setRevisado(false);
  void coreApi.get<Respuesta>(ruta).then(r=>{if(vivo)setDatos(r)}).catch((e:unknown)=>{if(vivo)setError(e instanceof Error?e.message:'No fue posible consultar la publicación.')});
  return()=>{vivo=false};
 },[ruta,revision]);
 const ver=async(a:Archivo)=>{
  if(lectura)return;setLectura(true);
  const ventana=window.open('about:blank','_blank');
  if(!ventana){setLectura(false);toast.error('Permite abrir ventanas para revisar el PDF.');return}
  ventana.opener=null;
  try{
   const enlace=a.tipo==='CONTRATO'?await crmBackend.prepararLecturaContratoAprobado(idContrato):await crmBackend.prepararLecturaAnexoContrato(idContrato,a.id);
   if('idContratoArchivo' in enlace&&enlace.idContratoArchivo!==a.id)throw new Error('La versión aprobada no coincide con el documento.');
   ventana.location.replace(enlace.urlLectura);
  }catch(e:unknown){ventana.close();toast.error(e instanceof Error?e.message:'No se pudo abrir el PDF.')}
  finally{setLectura(false)}
 };
 const guardar=async()=>{
  if(!elegido||bloqueo.current||motivo.trim().length<5||(!elegido.publicado&&!revisado))return;
  bloqueo.current=true;setOcupado(true);
  try{
   await coreApi.post<{publicado:boolean}>(ruta,{tipo:elegido.tipo,idDocumento:elegido.id,publicar:!elegido.publicado,motivo:motivo.trim()});
   toast.success(elegido.publicado?'Documento retirado del portal':'Documento publicado al cliente');setElegido(null);setRevision(v=>v+1);onUpdated?.();
  }catch(e:unknown){toast.error(e instanceof Error?e.message:'No se pudo cambiar la publicación.')}
  finally{bloqueo.current=false;setOcupado(false)}
 };
 return <section className="my-4 space-y-3 rounded-xl border border-brand-200 bg-white p-4">
  <div className="flex items-center gap-2"><Globe className="h-5 w-5 text-brand-700"/><h3 className="text-sm font-semibold text-brand-900">Publicación al Portal Cliente</h3></div>
  <p className="text-xs text-brand-600">Revisa cada PDF antes de autorizar su publicación. Retirar un documento no elimina el archivo ni cambia el contrato.</p>
  {error&&<div role="alert" className="text-xs text-red-700">{error} <button type="button" onClick={()=>setRevision(v=>v+1)} className="underline">Reintentar</button></div>}
  {!datos&&!error&&<p role="status" className="text-xs text-brand-500">Consultando documentos…</p>}
  {datos&&!datos.contratoFirmado&&<p className="rounded-lg bg-amber-50 p-2 text-xs text-amber-800">La publicación requiere un contrato vigente y firmado y una venta formalizada.</p>}
  {datos&&!datos.puedeGestionar&&<p className="text-xs text-brand-500">Consulta de estado. Tu cuenta no tiene permiso para publicar o retirar.</p>}
  {datos?.items.length===0&&<p className="text-xs text-brand-500">No hay archivos registrados.</p>}
  {datos?.items.map(a=><div key={a.tipo+':'+a.id} className="flex flex-wrap items-start gap-3 rounded-lg border border-brand-100 p-3">
   <FileText className="mt-1 h-4 w-4 shrink-0 text-brand-500"/><div className="min-w-0 flex-1"><p className="break-words text-sm font-semibold text-brand-900">{a.nombre}</p><p className="text-xs text-brand-500">{a.tipo} · v{a.version} · {a.vigente?'Vigente':'Histórico'}</p><p className={'mt-1 text-xs font-medium '+(a.publicado?'text-emerald-700':'text-amber-700')}>{a.publicado?'Publicado':'No publicado'}{a.fechaPublicacion?' · '+new Date(a.fechaPublicacion).toLocaleDateString('es-PE'):''}</p></div>
   <div className="flex flex-wrap gap-2">
   {a.vigente&&datos.contratoFirmado&&<button type="button" disabled={lectura||ocupado} onClick={()=>void ver(a)} className="inline-flex items-center gap-1 rounded-lg border border-brand-200 px-3 py-2 text-xs font-medium text-brand-800"><Eye className="h-4 w-4"/>Revisar PDF</button>}
   {datos.puedeGestionar&&(a.publicado||a.puedePublicar)&&<button type="button" disabled={ocupado} onClick={()=>{setElegido(a);setMotivo('');setRevisado(false)}} className={'inline-flex items-center gap-1 rounded-lg px-3 py-2 text-xs font-semibold '+(a.publicado?'border border-brand-200 text-brand-800':'bg-brand-900 text-white')}>{a.publicado?<Lock className="h-4 w-4"/>:<Globe className="h-4 w-4"/>}{a.publicado?'Retirar':'Publicar'}</button>}
   </div>
  </div>)}
  {elegido&&<div className="space-y-3 rounded-lg border border-brand-300 bg-brand-50 p-3">
   <p className="break-words text-sm font-semibold">{elegido.publicado?'Retirar':'Publicar'}: {elegido.nombre}</p>
   {!elegido.publicado&&<label className="flex items-start gap-2 text-xs"><input type="checkbox" checked={revisado} onChange={e=>setRevisado(e.target.checked)} disabled={ocupado}/>He revisado el PDF y confirmo que corresponde a este contrato y comprador.</label>}
   <label className="block text-xs font-medium">Motivo de la acción<textarea value={motivo} onChange={e=>setMotivo(e.target.value)} maxLength={500} disabled={ocupado} className="mt-1 block w-full rounded-lg border border-brand-200 bg-white p-2" rows={2}/></label>
   <div className="flex gap-2"><button type="button" disabled={ocupado||motivo.trim().length<5||(!elegido.publicado&&!revisado)} onClick={()=>void guardar()} className="rounded-lg bg-brand-900 px-3 py-2 text-xs font-semibold text-white disabled:opacity-50">{ocupado?'Guardando…':'Confirmar'}</button><button type="button" disabled={ocupado} onClick={()=>setElegido(null)} className="rounded-lg border border-brand-200 px-3 py-2 text-xs">Cancelar</button></div>
  </div>}
 </section>
}
