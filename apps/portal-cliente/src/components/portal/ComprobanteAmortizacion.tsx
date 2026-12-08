import {useEffect,useRef,useState,type FormEvent} from 'react';
import {Button} from '../ui/Button';
import {portalFlujoPrepago,type CotizacionPrepago} from '../../lib/portalFlujoPrepago';
import {portalCoreGet} from '../../lib/portalCoreApi';
import {supabase} from '../../lib/supabase';
import {formatCurrency} from '../../utils/format';
import {fechaLima} from '../../utils/cuotasPrepago';
import type {PortalMetodoPago,PortalCargaVoucher,PortalCuentaReceptora,PortalVouchersResponse} from '../../types/portal-vouchers';

const mimes=['application/pdf','image/jpeg','image/png','image/webp'];
async function subir(carga:PortalCargaVoucher,archivo:File){
 const url=new URL(carga.urlCarga);
 if(carga.bucket!=='vouchers-ventas-private'||carga.tipoMime!==archivo.type||carga.maxBytes<archivo.size||
 url.protocol!=='https:'||!url.hostname.endsWith('.supabase.co')||!url.pathname.endsWith('/'+carga.claveArchivo))throw new Error('Autorización de carga inválida.');
 const token=url.searchParams.get('token');if(!token)throw new Error('Falta la autorización privada.');
 const res=await supabase.storage.from(carga.bucket).uploadToSignedUrl(carga.claveArchivo,token,archivo,{contentType:archivo.type,upsert:false});
 if(res.error)throw new Error('No se pudo subir el comprobante: '+res.error.message);
}
export function ComprobanteAmortizacion({q,metodos,onCambio,onBloqueoCambio}:{q:CotizacionPrepago;metodos:PortalMetodoPago[];onCambio:()=>void;onBloqueoCambio?:(v:boolean)=>void}){
 const [metodo,setMetodo]=useState(q.evidencia?.idMetodoPago?String(q.evidencia.idMetodoPago):'');
 const [cuentas,setCuentas]=useState<PortalCuentaReceptora[]>([]);
 const [cuenta,setCuenta]=useState(q.evidencia?.idCuenta?String(q.evidencia.idCuenta):'');
 const [errorCuentas,setErrorCuentas]=useState<string|null>(null);
 useEffect(()=>{const ctrl=new AbortController();void portalCoreGet<PortalVouchersResponse>('/portal-cliente/vouchers',ctrl.signal).then(x=>{if(!ctrl.signal.aborted)setCuentas(x.cuentas??[]);}).catch(e=>{if(!ctrl.signal.aborted)setErrorCuentas(e instanceof Error?e.message:'No se pudieron consultar las cuentas.');});return()=>ctrl.abort();},[]);
 const compatibles=cuentas.filter(x=>x.moneda==='PEN'&&x.metodos.includes(Number(metodo))&&x.tipo!=='CAJA');
 const [fecha,setFecha]=useState(q.evidencia?.fechaDeclarada??fechaLima());
 const [numero,setNumero]=useState(q.evidencia?.numeroOperacion??'');
 const monto=q.montoCotizado.toFixed(2);
 const [archivo,setArchivo]=useState<File|null>(null);
 const [error,setError]=useState<string|null>(null);const [ocupado,setOcupado]=useState(false);
 const id=useRef(q.evidencia?.estado==='PREPARADA'&&Date.parse(q.evidencia.expiraEn)>Date.now()?q.evidencia.idCarga:crypto.randomUUID());
 const subido=useRef(false),enCurso=useRef(false),preparado=useRef(q.evidencia?.estado==='PREPARADA'&&Date.parse(q.evidencia.expiraEn)>Date.now());
 useEffect(()=>{onBloqueoCambio?.(ocupado||subido.current);},[ocupado,onBloqueoCambio]);
 const cargaPrevia=q.evidencia?.estado==='PREPARADA'&&Date.parse(q.evidencia.expiraEn)>Date.now();
 async function registrar(reintento=false){
  if(enCurso.current)return;enCurso.current=true;setOcupado(true);setError(null);
  try{
   if(!subido.current&&!reintento){
    if(!archivo||!mimes.includes(archivo.type)||archivo.size<1||archivo.size>5242880||!metodos.some(m=>m.idMetodoPago===Number(metodo))||!compatibles.some(x=>x.idCuenta===Number(cuenta))||!numero.trim()||!fecha||fecha>fechaLima()||!/^\d{1,12}(\.\d{1,2})?$/.test(monto)||Number(monto)<=0)throw new Error('Complete los datos reales y adjunte un PDF o imagen de hasta 5 MiB.');
    const carga=await portalFlujoPrepago.preparar({idSolicitud:q.idSolicitud,idCarga:id.current,idMetodoPago:Number(metodo),idCuenta:Number(cuenta),fechaOperacion:fecha,numeroOperacion:numero.trim(),monto:Number(monto),nombreArchivo:archivo.name,tipoMime:archivo.type,tamanioBytes:archivo.size});
    preparado.current=true;
    await subir(carga,archivo);subido.current=true;
   }
   await portalFlujoPrepago.registrar(id.current);subido.current=false;onBloqueoCambio?.(false);onCambio();
  }catch(e){setError(e instanceof Error?e.message:'No se pudo registrar.');}
  finally{enCurso.current=false;setOcupado(false);}
 }
 const campo='mt-1 block w-full rounded-field border border-slateux-300 p-2.5 text-sm';
 return <form className="space-y-3 rounded-xl border border-slateux-200 p-4" onSubmit={(e:FormEvent)=>{e.preventDefault();void registrar();}}>
 <h3 className="font-semibold">Comprobante de amortización</h3>
 <p className="text-sm">Importe exacto a pagar: <strong>{formatCurrency(q.montoCotizado)}</strong>. Transfiere únicamente este importe: ni más ni menos. Registra los datos bancarios reales; no realices otra transferencia para subsanar un comprobante.</p>
 {!q.vigenteHoy&&<p className="text-sm text-warn-700">La fecha de la propuesta cambió. Finanzas deberá resolver la conciliación antes de aplicar.</p>}
 <fieldset disabled={ocupado||subido.current} className="grid gap-3 sm:grid-cols-2">
 <label className="text-sm">Medio de pago<select className={campo} value={metodo} disabled={preparado.current} onChange={e=>{setMetodo(e.target.value);setCuenta('');}} required><option value="">Seleccionar</option>{metodos.map(m=><option key={m.idMetodoPago} value={m.idMetodoPago}>{m.nombre}</option>)}</select></label>
 <label className="text-sm">Cuenta receptora<select className={campo} value={cuenta} disabled={preparado.current&&(!cargaPrevia||!!q.evidencia?.idCuenta)} onChange={e=>setCuenta(e.target.value)} required><option value="">Seleccionar cuenta</option>{compatibles.map(x=><option key={x.idCuenta} value={x.idCuenta}>{x.nombre} · {x.moneda}</option>)}</select>{errorCuentas&&<span role="alert" className="block text-danger-700">{errorCuentas}</span>}</label>
 <label className="text-sm">Fecha bancaria<input className={campo} type="date" value={fecha} max={fechaLima()} disabled={preparado.current} onChange={e=>setFecha(e.target.value)} required/></label>
 <label className="text-sm">Número de operación<input className={campo} value={numero} maxLength={100} disabled={preparado.current} onChange={e=>setNumero(e.target.value)} required/></label>
 <label className="text-sm">Importe transferido<input className={campo+' bg-slateux-50'} value={monto} inputMode="decimal" readOnly aria-readonly="true" required/></label>
 <label className="text-sm sm:col-span-2">Archivo privado<input className={campo} type="file" accept={mimes.join(',')} onChange={e=>setArchivo(e.target.files?.[0]??null)} /></label>
 </fieldset>
 {error&&<p role="alert" className="text-sm text-danger-700">{error}</p>}
 <div className="flex flex-wrap gap-2"><Button type="submit" loading={ocupado}>{subido.current?'Reintentar registro':'Enviar comprobante'}</Button>
 {((cargaPrevia&&!!q.evidencia?.idCuenta)||subido.current)&&<Button type="button" variant="secondary" disabled={ocupado} onClick={()=>void registrar(true)}>Reanudar registro de archivo subido</Button>}</div>
 <p className="text-xs text-slateux-600">El saldo solo cambia después de la aprobación y aplicación financiera.</p></form>;
}
