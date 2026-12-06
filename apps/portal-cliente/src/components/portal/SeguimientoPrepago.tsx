import {descargarResumenAtencion} from './descargarResumenAtencion';
import {useEffect,useState,useRef} from 'react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {portalPrepago} from '../../lib/portalPrepago';
import {atencionAbierta,estadosAtencion,modalidades} from '../../utils/prepago';
import {formatCurrency} from '../../utils/format';
import {ApiError} from '../../lib/apiClient';
import type {AtencionPrepago,SolicitudAtencion,ModalidadPrepago} from '../../types/portal-prepago';
import {montoSolicitud} from '../../utils/prepago';

export function SeguimientoPrepago({idVenta,codigoVenta,modo,monto,valido,permitido}:{idVenta:number;codigoVenta:string;modo:ModalidadPrepago;monto:string;valido:boolean;permitido:boolean}) {
 const [items,setItems]=useState<AtencionPrepago[]|null>(null);
 const [revision,setRevision]=useState(0);
 const [error,setError]=useState<string|null>(null);
 const [envioError,setEnvioError]=useState<string|null>(null);
 const [enviando,setEnviando]=useState(false);
 const pendiente=useRef<SolicitudAtencion|null>(null);
 const enCurso=useRef(false);
 const vivo=useRef(true);
 useEffect(()=>{vivo.current=true;return()=>{vivo.current=false;}},[]);
 useEffect(()=>{
  const c=new AbortController();setItems(null);setError(null);
  void portalPrepago.atenciones(c.signal).then(r=>{if(!c.signal.aborted)setItems(r.items.filter(a=>a.idVenta===idVenta));})
   .catch(e=>{if(!c.signal.aborted)setError(e instanceof Error?e.message:'No se pudieron consultar las solicitudes.');});
  return()=>c.abort();
 },[idVenta,revision]);
 const abierta=items?.some(atencionAbierta)??false;
 async function solicitar(){
  if(enCurso.current||!permitido||(!pendiente.current&&(!valido||abierta||!items)))return;
  enCurso.current=true;setEnviando(true);setEnvioError(null);
  try{
   if(!pendiente.current)pendiente.current={idSolicitud:crypto.randomUUID(),idVenta,modalidad:modo,montoReferencial:montoSolicitud(modo,monto)};
   const r=await portalPrepago.solicitar(pendiente.current);
   pendiente.current=null;
   if(vivo.current){setItems(prev=>[r,...(prev??[]).filter(a=>a.idSolicitud!==r.idSolicitud)]);setRevision(v=>v+1);}
  }catch(e){
   if(vivo.current){
    if(e instanceof ApiError&&[400,403,409].includes(e.status)){pendiente.current=null;setRevision(v=>v+1);}
    setEnvioError(e instanceof ApiError&&e.status===409?'Ya existe una atención abierta o la venta no está disponible. Actualiza el seguimiento.':'No se confirmó la solicitud. Reintenta para consultar el mismo identificador.');
   }
  }finally{enCurso.current=false;if(vivo.current)setEnviando(false);}
 }
 return <Card as="section"><CardHeader title="Solicitudes de atención financiera" description="Consulta el estado y los mensajes de Finanzas. No son pagos."
 action={<Button size="sm" variant="secondary" disabled={enviando} onClick={()=>setRevision(v=>v+1)}>Actualizar</Button>}/>
 <div className="space-y-3 p-4">
 {items===null&&!error&&<p role="status" className="text-sm text-slateux-600">Consultando solicitudes…</p>}
 {error&&<p role="alert" className="text-sm text-danger-700">{error}</p>}
 {items?.length===0&&<p className="text-sm text-slateux-600">Aún no hay solicitudes para este lote.</p>}
 {items?.map(a=><article key={a.idSolicitud} className="rounded-xl border border-slateux-200 p-3">
 <div className="flex flex-wrap items-center justify-between gap-2"><strong className="text-sm text-ink-800">{modalidades[a.modalidad]}</strong>
 <span className={'rounded-full px-2.5 py-1 text-xs font-semibold '+(atencionAbierta(a)?'bg-warn-50 text-warn-700':'bg-slateux-100 text-slateux-700')}>{estadosAtencion[a.estado]}</span></div>
 <p className="mt-2 text-xs text-slateux-600">{a.montoReferencial==null?'Liquidación por evaluar':'Capital referencial: '+formatCurrency(a.montoReferencial)} · {new Date(a.actualizadoEn).toLocaleString('es-PE',{timeZone:'America/Lima'})}</p>
 {a.mensajeFinanzas&&<p className="mt-2 whitespace-pre-wrap break-words rounded-field bg-slateux-50 p-3 text-sm">{a.mensajeFinanzas}</p>}
 <Button type="button" size="sm" variant="secondary" className="mt-2" onClick={()=>descargarResumenAtencion(a,codigoVenta)}>Descargar resumen informativo</Button>
 {a.estado==='REQUIERE_INFORMACION'&&<p className="mt-2 text-xs text-warn-700">Contacta a tu asesor o Finanzas para proporcionar la información solicitada.</p>}</article>)}
 {permitido&&<><p className="text-xs text-slateux-600">Puedes pedir orientación aun si el cálculo requiere regularización. No deposites dinero basándote en esta solicitud.</p>
 {abierta&&<p className="text-xs text-warn-700">Ya tienes una solicitud abierta para este lote.</p>}
 {pendiente.current&&<p className="text-xs text-warn-700">Se conserva la solicitud anterior para reintentar sin duplicarla.</p>}
 {envioError&&<p role="alert" className="text-sm text-danger-700">{envioError}</p>}
 <Button type="button" loading={enviando} disabled={!pendiente.current&&(!valido||abierta||!items)} onClick={()=>void solicitar()}>{pendiente.current?'Reintentar misma solicitud':'Solicitar atención de Finanzas'}</Button></>}
 <p className="text-xs text-slateux-500">Se muestran hasta las 100 solicitudes más recientes de tu cuenta.</p>
 </div></Card>;
}
