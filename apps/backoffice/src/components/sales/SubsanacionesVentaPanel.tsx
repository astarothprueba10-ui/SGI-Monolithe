import { nombreVisibleComprobante } from '../../utils/constanciaEfectivo';
import { useEffect,useState } from 'react';
import { AlertTriangleIcon,UploadIcon } from 'lucide-react';
import { toast } from 'sonner';
import { useAuth } from '../../contexts/AuthContext';
import { crmBackend,type CrmSubsanacionVentaPendiente,type CrmSubsanacionesVenta } from '../../services/crmBackend';
import { Button } from '../ui/Button';
import {CuentaReceptoraSelect,useCuentasComerciales,cuentasCompatibles} from './CuentaReceptoraSelect';
import { Input } from '../ui/Field';

export function SubsanacionesVentaPanel({idVenta,onSubsanado}:{idVenta:number;onSubsanado:()=>void}){
 const {can}=useAuth();
 const cuentas=useCuentasComerciales();
 const [cuenta,setCuenta]=useState<number|null>(null);
 const [fecha,setFecha]=useState('');
 const hoy=new Intl.DateTimeFormat('sv-SE',{timeZone:'America/Lima'}).format(new Date());
 const autorizado=can('sales.view')&&can('sales.create');
 const [datos,setDatos]=useState<CrmSubsanacionesVenta|null>(null);
 const [error,setError]=useState('');
 const [revision,setRevision]=useState(0);
 const [seleccion,setSeleccion]=useState<CrmSubsanacionVentaPendiente|null>(null);
 const [archivo,setArchivo]=useState<File|null>(null);
 const [referencia,setReferencia]=useState('');
 const [cargando,setCargando]=useState(false);
 useEffect(()=>{
   if(!autorizado)return;
   let activo=true;setDatos(null);setError('');setSeleccion(null);setArchivo(null);
   void crmBackend.subsanacionesVenta(idVenta).then(r=>{if(activo)setDatos(r);}).catch(e=>{if(activo)setError(e instanceof Error?e.message:'No fue posible consultar observaciones.');});
   return()=>{activo=false;};
 },[autorizado,idVenta,revision]);
 if(!autorizado)return null;
 if(error)return <section className="rounded-xl border border-brand-100 p-3 text-xs text-brand-600">No se pudieron consultar las observaciones comerciales. <button type="button" className="underline" onClick={()=>setRevision(x=>x+1)}>Reintentar</button></section>;
 if(!datos?.items.length)return null;
 const efectivo=datos.metodo==='EFECTIVO';
 const valido=!!cuenta&&!!fecha&&fecha<=hoy&&fecha>='2000-01-01'&&cuentasCompatibles(cuentas.cuentas,datos.metodo??'').some(c=>c.idCuenta===cuenta);
 const enviar=async()=>{
   if(!seleccion||!archivo||!valido||cargando||(!efectivo&&referencia.trim().length<4))return;
   setCargando(true);
   try{
      await crmBackend.subsanarComprobanteVenta(idVenta,seleccion.idObservacion,archivo,efectivo?null:referencia.trim(),cuenta!,fecha);
      toast.success('Comprobante corregido y enviado a Finanzas');
      setSeleccion(null);setArchivo(null);setRevision(x=>x+1);onSubsanado();window.dispatchEvent(new Event('sgi:financiamiento-alertas-actualizadas'));
   }catch(e){toast.error('No se completó la subsanación',{description:e instanceof Error?e.message:'Revise el archivo e intente nuevamente.'});}
   finally{setCargando(false);}
 };
 return <section className="space-y-3 rounded-xl border border-amber-200 bg-amber-50/50 p-4">
  <h3 className="flex items-center gap-2 text-sm font-semibold text-amber-900"><AlertTriangleIcon className="h-4 w-4"/>Observaciones de Finanzas pendientes</h3>
  <p className="text-xs text-brand-600">Corrija únicamente el comprobante observado. El archivo anterior se conserva para auditoría. El pago seguirá pendiente de revisión; no se modificarán los importes pactados.</p>
  {datos.items.map(item=><div key={item.idObservacion} className="space-y-2 rounded-lg border border-brand-100 bg-white p-3">
    <p className="text-xs font-semibold text-brand-900">{nombreVisibleComprobante(item.nombreArchivo??'Comprobante faltante')}</p>
    <p className="text-xs text-amber-900 break-words">{item.motivo}</p>
    {seleccion?.idObservacion===item.idObservacion?<div className="space-y-2">
      {!efectivo&&<label className="block text-xs">Referencia correcta<Input value={referencia} maxLength={80} onChange={e=>setReferencia(e.target.value)} disabled={cargando}/></label>}
      <CuentaReceptoraSelect cuentas={cuentas.cuentas} metodo={datos.metodo??''} valor={cuenta} onChange={setCuenta} disabled={cargando} cargando={cuentas.cargando} error={cuentas.error}/>
      <label className="block text-xs">Fecha real de operación<Input type="date" min="2000-01-01" max={hoy} value={fecha} onChange={e=>setFecha(e.target.value)} disabled={cargando} required/></label>
      <label className="block text-xs">Comprobante corregido (PDF, JPG, PNG o WebP · máximo 5 MB)
        <input type="file" accept=".pdf,.jpg,.jpeg,.png,.webp" disabled={cargando} className="mt-1 block w-full text-xs" onChange={e=>{
          const a=e.target.files?.[0]??null;
          if(a&&(a.size<1||a.size>5242880||a.name.length>255||!['application/pdf','image/jpeg','image/png','image/webp'].includes(a.type))){toast.error('Archivo no válido.');e.target.value='';setArchivo(null);return;}
          setArchivo(a);
        }}/>
      </label>
      <div className="flex flex-wrap gap-2">
        <Button size="sm" variant="secondary" disabled={cargando} onClick={()=>{setSeleccion(null);setArchivo(null);}}>Cancelar</Button>
        <Button size="sm" variant="primary" disabled={!archivo||!valido||cargando||(!efectivo&&referencia.trim().length<4)} icon={UploadIcon} onClick={()=>void enviar()}>{cargando?'Enviando…':'Enviar a Finanzas'}</Button>
      </div>
    </div>:<Button size="sm" variant="secondary" disabled={cargando} onClick={()=>{setSeleccion(item);setArchivo(null);setReferencia(item.referencia??'');setCuenta(datos.idCuentaDeclarada??null);setFecha(datos.fechaOperacionDeclarada??'');}}>Subsanar comprobante</Button>}
  </div>)}
 </section>;
}
