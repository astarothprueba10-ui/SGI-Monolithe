import {useEffect,useMemo,useState,type FormEvent} from 'react';
import {AlertCircle,FileUp,Search,Trash2,CheckCircle2} from 'lucide-react';
import {toast} from 'sonner';
import {Modal} from '../ui/Modal';
import {Button,IconButton} from '../ui/Button';
import {Input,Select} from '../ui/Field';
import {moneySeparacion} from './separacionesFinanceFormat';
import {crearConstanciaEfectivoCuotas} from '../../utils/constanciaEfectivo';
import {crmBackend,type CrmOpcionesRegistroCuota,type CrmCuentasVenta,type CrmCargaCobroCuotas,type CrmPrepararCobroCuotasInput} from '../../services/crmBackend';

const MIMES=['application/pdf','image/jpeg','image/png','image/webp'];
const hoyLima=()=>{const p=new Intl.DateTimeFormat('en-CA',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date());const get=(t:string)=>p.find(v=>v.type===t)?.value??'';return get('year')+'-'+get('month')+'-'+get('day');};
const fecha=(d:string)=>d.split('-').reverse().join('/');
const archivoValido=(a:File)=>a.size>0&&a.size<=5242880&&a.name.length<=180&&MIMES.includes(a.type);
type Intento={req:CrmPrepararCobroCuotasInput;archivos:File[];carga?:CrmCargaCobroCuotas;subidos:number;registrando:boolean};
export function NuevoVoucherCuotaModal({open,onClose,onRegistrado}:{open:boolean;onClose:()=>void;onRegistrado:()=>void}){
 const [opciones,setOpciones]=useState<CrmOpcionesRegistroCuota|null>(null);
 const [cuentas,setCuentas]=useState<CrmCuentasVenta|null>(null);
 const [busqueda,setBusqueda]=useState('');
 const [consulta,setConsulta]=useState('');
 const [idVenta,setIdVenta]=useState('');
 const [seleccion,setSeleccion]=useState<number[]>([]);
 const [idMetodo,setIdMetodo]=useState('');
 const [idCuenta,setIdCuenta]=useState('');
 const [fechaOperacion,setFechaOperacion]=useState(hoyLima);
 const [referencia,setReferencia]=useState('');
 const [archivos,setArchivos]=useState<File[]>([]);
 const [consultando,setConsultando]=useState(false);
 const [guardando,setGuardando]=useState(false);
 const [error,setError]=useState('');
 const [errorCuentas,setErrorCuentas]=useState('');
 const [intento,setIntento]=useState<Intento|null>(null);
 const bloqueado=guardando||intento!==null;
 useEffect(()=>{if(!open||bloqueado)return;const t=window.setTimeout(()=>setConsulta(busqueda.trim()),350);return()=>window.clearTimeout(t);},[open,busqueda,bloqueado]);
 useEffect(()=>{
  if(!open||bloqueado)return;
  let vivo=true;setConsultando(true);setError('');setSeleccion([]);setIdVenta('');setIdCuenta('');
  void crmBackend.opcionesRegistroVoucherCuota(consulta,100).then(r=>{if(vivo)setOpciones(r);}).catch(e=>{if(vivo){setOpciones(null);setError(e instanceof Error?e.message:'No se pudieron consultar las cuotas.');}}).finally(()=>{if(vivo)setConsultando(false);});
  return()=>{vivo=false;};
 },[open,consulta]);
 useEffect(()=>{
  if(!open)return;let vivo=true;setErrorCuentas('');
  void crmBackend.cuentasReceptorasVenta().then(r=>{if(vivo)setCuentas(r);}).catch(e=>{if(vivo){setCuentas(null);setErrorCuentas(e instanceof Error?e.message:'No se pudieron consultar las cuentas receptoras.');}});
  return()=>{vivo=false;};
 },[open]);
 const ventas=useMemo(()=>Array.from(new Map((opciones?.items??[]).map(i=>[i.id_venta,i])).values()),[opciones]);
 const venta=ventas.find(v=>v.id_venta===Number(idVenta));
 const cuotas=(opciones?.items??[]).filter(c=>c.id_venta===Number(idVenta));
 const elegidas=cuotas.filter(c=>seleccion.includes(c.id_cuota)&&!c.en_revision&&Number(c.saldo_pendiente)>0);
 const centavos=elegidas.reduce((n,c)=>n+Math.round(Number(c.saldo_pendiente)*100),0);
 const moneda=venta?.moneda??'PEN';
 const metodo=opciones?.metodos.find(m=>m.idMetodoPago===Number(idMetodo));
 const efectivo=metodo?.codigo==='EFECTIVO';
 const tipo=efectivo?'CAJA':metodo?.codigo==='YAPE_PLIN'?'BILLETERA_DIGITAL':['TRANSFERENCIA','DEPOSITO'].includes(metodo?.codigo??'')?'BANCO':null;
 const compatibles=(cuentas?.cuentas??[]).filter(c=>c.tipo===tipo&&c.moneda===moneda);
 const cuenta=compatibles.find(c=>c.idCuenta===Number(idCuenta));
 const valido=Boolean(venta&&venta.comprador&&elegidas.length>0&&elegidas.length===seleccion.length&&centavos>0&&cuenta&&metodo&&fechaOperacion&&fechaOperacion<=hoyLima()&&(efectivo||referencia.trim().length>=4&&archivos.length>=1&&archivos.length<=8&&archivos.every(archivoValido)));
 const cerrar=()=>{if(!guardando)onClose();};
 const limpiar=()=>{setIntento(null);setSeleccion([]);setIdVenta('');setIdMetodo('');setIdCuenta('');setReferencia('');setArchivos([]);setBusqueda('');setConsulta('');setFechaOperacion(hoyLima());setError('');};
 const registrar=async(e:FormEvent<HTMLFormElement>)=>{
  e.preventDefault();if(guardando||(!intento&&!valido))return;setGuardando(true);setError('');
  try{
   let t=intento;
   if(!t){
    if(!venta||!cuenta||!metodo)throw new Error('Seleccione venta, cuotas y cuenta.');
    const docs=efectivo?[await crearConstanciaEfectivoCuotas({venta:venta.codigo_venta,cliente:venta.comprador??'',proyecto:venta.proyecto??'Proyecto no disponible',lote:venta.lote??'—',cuotas:elegidas.map(c=>({numero:c.numero_cuota,centavos:Math.round(Number(c.saldo_pendiente)*100)})),centavos,moneda,cuenta:cuenta.nombre,fechaOperacion})]:archivos;
    t={req:{idSolicitud:crypto.randomUUID(),idVenta:venta.id_venta,cuotas:elegidas.map(c=>c.id_cuota),montoEsperado:centavos/100,idMetodoPago:metodo.idMetodoPago,idCuentaFinanciera:cuenta.idCuenta,fechaOperacion,numeroOperacion:efectivo?null:referencia.trim(),archivos:docs.map(a=>({nombreArchivo:a.name,tipoMime:a.type,tamanioBytes:a.size}))},archivos:docs,subidos:0,registrando:false};setIntento(t);
   }
   if(!t.carga){const carga=await crmBackend.prepararCobroCuotas(t.req);if(carga.archivos.length!==t.archivos.length||carga.idCarga!==t.req.idSolicitud)throw new Error('La autorización de archivos no coincide.');t={...t,carga};setIntento(t);}
   const carga=t.carga!;
   for(let i=t.subidos;i<t.archivos.length;i++){
    await crmBackend.subirArchivoVoucherCuota(carga.archivos[i],t.archivos[i]);
    t={...t,subidos:i+1};setIntento(t);
   }
   t={...t,registrando:true};setIntento(t);
   const resultado=await crmBackend.registrarVoucherCuotaPendiente(carga.idCarga);
   toast.success(resultado.reutilizado?'Cobro recuperado':'Cobro registrado',{description:'Pendiente de verificación financiera. Aún no disminuye el saldo.'});
   limpiar();onRegistrado();onClose();
  }catch(e:unknown){setError(e instanceof Error?e.message:'No se pudo registrar el cobro.');}finally{setGuardando(false);}
 };
 return <Modal open={open} onClose={cerrar} title="Registrar cobro de cuotas" description="Selecciona las cuotas y declara el ingreso para revisión de Finanzas." width="max-w-3xl">
  <form className="space-y-4" onSubmit={e=>void registrar(e)}>
   {!intento&&<>
    <label className="block text-xs text-brand-700">Buscar venta o lote
     <div className="relative mt-1"><Search className="absolute left-3 top-3 h-4 w-4 text-brand-400"/><Input className="pl-9" value={busqueda} maxLength={120} placeholder="Ej. VTA-2026-0001 o MZ-D-L34" onChange={e=>setBusqueda(e.target.value)} onKeyDown={e=>{if(e.key==='Enter')e.preventDefault();}} disabled={guardando}/></div>
    </label>
    <label className="block text-xs text-brand-700">Venta / lote
     <Select className="mt-1" value={idVenta} disabled={consultando||guardando} onChange={e=>{setIdVenta(e.target.value);setSeleccion([]);setIdCuenta('');}}>
      <option value="">Seleccionar venta</option>{ventas.map(v=><option key={v.id_venta} value={v.id_venta}>{v.codigo_venta}{v.lote?' · '+v.lote:''}{v.comprador?' · '+v.comprador:''}</option>)}
     </Select>
     {consultando&&<span className="mt-1 block text-brand-500">Consultando…</span>}
     {!consultando&&opciones?.items.length===0&&<span className="mt-1 block text-brand-500">No hay cuotas pendientes para esta búsqueda.</span>}
    </label>
    {venta&&<>
     <div className="rounded-lg border border-brand-100 bg-brand-50 p-3 text-sm"><p className="font-semibold text-brand-900">{venta.comprador||'Titular no disponible'}</p><p className="mt-1 text-xs text-brand-600">{venta.proyecto||'—'} · {venta.lote||'—'} · {venta.codigo_venta}</p></div>
     <div className="space-y-2">
      <p className="text-sm font-semibold text-brand-900">Cuotas pendientes</p>
      <div className="max-h-56 overflow-y-auto rounded-lg border border-brand-100">
       {cuotas.map(c=><label key={c.id_cuota} className={'flex items-center gap-3 border-b border-brand-100 p-3 last:border-b-0 '+(c.en_revision?'bg-brand-50 text-brand-400':'hover:bg-brand-50')}>
        <input type="checkbox" checked={seleccion.includes(c.id_cuota)} disabled={c.en_revision||guardando} onChange={e=>setSeleccion(old=>e.target.checked?[...old,c.id_cuota]:old.filter(id=>id!==c.id_cuota))}/>
        <span className="flex-1 text-xs"><strong className="block">Cuota {c.numero_cuota}</strong><span>Vence {fecha(c.fecha_vencimiento)}{c.en_revision?' · Cobro por resolver':''}</span></span><strong className="whitespace-nowrap text-sm">{moneySeparacion(c.saldo_pendiente,moneda)}</strong>
       </label>)}
      </div>
     </div>
    </>}
    <div className="flex items-center justify-between rounded-lg border border-brand-200 bg-brand-50 p-3"><div><p className="text-xs text-brand-600">Importe total a registrar</p><p className="text-xs text-brand-500">{elegidas.length} cuota(s)</p></div><p aria-label="Importe total calculado" className="text-lg font-semibold tabular-nums text-brand-900">{moneySeparacion(centavos/100,moneda)}</p></div>
    <div className="grid gap-3 sm:grid-cols-2">
     <label className="text-xs text-brand-700">Método de pago<Select className="mt-1" value={idMetodo} onChange={e=>{setIdMetodo(e.target.value);setIdCuenta('');setReferencia('');setArchivos([]);}} disabled={!venta||guardando}><option value="">Seleccionar método</option>{opciones?.metodos.filter(m=>['EFECTIVO','TRANSFERENCIA','DEPOSITO','YAPE_PLIN'].includes(m.codigo)).map(m=><option key={m.idMetodoPago} value={m.idMetodoPago}>{m.nombre}</option>)}</Select></label>
     <label className="text-xs text-brand-700">Cuenta receptora<Select className="mt-1" value={idCuenta} disabled={!metodo||guardando} onChange={e=>setIdCuenta(e.target.value)}><option value="">Seleccionar cuenta</option>{compatibles.map(c=><option key={c.idCuenta} value={c.idCuenta}>{c.nombre} · {c.moneda}</option>)}</Select>{errorCuentas&&<span className="block text-rose-700">{errorCuentas}</span>}{metodo&&cuentas&&!compatibles.length&&<span className="block text-amber-700">No hay cuentas activas compatibles.</span>}</label>
     <label className="text-xs text-brand-700">Fecha de operación<Input className="mt-1" type="date" value={fechaOperacion} max={hoyLima()} onChange={e=>setFechaOperacion(e.target.value)} disabled={guardando}/></label>
     <label className="text-xs text-brand-700">Número de operación<Input className="mt-1" value={efectivo?'No aplica':referencia} maxLength={100} readOnly={efectivo} disabled={guardando} onChange={e=>setReferencia(e.target.value)} placeholder="Referencia bancaria"/></label>
    </div>
    {efectivo?<div className="flex items-center gap-2 rounded-lg border border-brand-100 p-3 text-xs text-brand-700"><CheckCircle2 className="h-4 w-4 shrink-0"/>Se generará una declaración interna de efectivo pendiente de verificación. No necesitas adjuntar voucher.</div>:<div className="space-y-2">
     <label className="block text-xs text-brand-700">Comprobantes (PDF, JPG, PNG o WebP)
      <input type="file" multiple accept=".pdf,.jpg,.jpeg,.png,.webp" disabled={guardando} className="mt-1 block w-full rounded-lg border border-brand-200 p-2" onChange={e=>{const nuevos=Array.from(e.target.files??[]);e.target.value='';if(nuevos.some(a=>!archivoValido(a))||archivos.length+nuevos.length>8){toast.error('Máximo 8 documentos de hasta 5 MiB cada uno.');return;}setArchivos(old=>[...old,...nuevos]);}}/>
     </label>
     {archivos.map((a,i)=><div key={i} className="flex items-center justify-between gap-2 rounded-md border border-brand-100 px-3 py-1.5 text-xs"><span className="break-all">{a.name}</span><IconButton icon={Trash2} label="Quitar archivo" onClick={()=>setArchivos(old=>old.filter((_,j)=>i!==j))}/></div>)}
     <p className="text-xs text-brand-500">Hasta 8 archivos privados de un mismo ingreso. Si son ingresos distintos, registra cada operación por separado.</p>
    </div>}
   </>}
   {intento&&<div className="rounded-lg border border-brand-100 p-3 text-xs text-brand-700"><p className="font-medium">Registro pendiente de finalizar</p><p>Archivos subidos: {intento.subidos}/{intento.archivos.length}. Puedes reintentar sin generar otro pago.</p>{!intento.registrando&&!guardando&&<Button size="sm" variant="ghost" onClick={()=>{setIntento(null);setError('');}}>Descartar intento sin registrar pago</Button>}</div>}
   {error&&<p role="alert" className="flex items-start gap-2 rounded-lg bg-rose-50 p-3 text-xs text-rose-800"><AlertCircle className="h-4 w-4 shrink-0"/>{error}</p>}
   <div className="flex justify-end gap-2 border-t border-brand-100 pt-4"><Button variant="secondary" disabled={guardando} onClick={cerrar}>Cerrar</Button><Button type="submit" variant="primary" icon={FileUp} disabled={guardando||(!intento&&!valido)}>{guardando?'Registrando…':intento?'Reintentar registro':'Registrar cobro pendiente'}</Button></div>
  </form>
 </Modal>;
}
