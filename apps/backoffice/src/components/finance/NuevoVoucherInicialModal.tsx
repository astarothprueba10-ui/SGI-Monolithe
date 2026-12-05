import {useEffect,useMemo,useState,type FormEvent} from 'react';
import {AlertCircle,FilePlus2,Search} from 'lucide-react';
import {toast} from 'sonner';
import {Modal} from '../ui/Modal';
import {currency} from '../../utils/format';
import {crearConstanciaEfectivoCuotas} from '../../utils/constanciaEfectivo';
import {
 crmBackend,type CrmOpcionesRegistroInicial
} from '../../services/crmBackend';

const mimes=['application/pdf','image/jpeg','image/png','image/webp'];
const fechaHoy=()=>{
 const p=new Intl.DateTimeFormat('es-PE',{
  timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'
 }).formatToParts(new Date());
 const val=(x:string)=>p.find(y=>y.type===x)?.value??'';
 return `${val('year')}-${val('month')}-${val('day')}`;
};
export function NuevoVoucherInicialModal({
 open,onClose,onRegistrado
}:{
 open:boolean;onClose:()=>void;onRegistrado:()=>void;
}){
 const [opciones,setOpciones]=useState<CrmOpcionesRegistroInicial|null>(null);
 const [busqueda,setBusqueda]=useState('');
 const [filtro,setFiltro]=useState('');
 const [planId,setPlanId]=useState('');
 const [metodo,setMetodo]=useState('');
 const [fechaOperacion,setFechaOperacion]=useState(fechaHoy);
 const [numeroOperacion,setNumeroOperacion]=useState('');
 const [archivo,setArchivo]=useState<File|null>(null);
 const [idCarga,setIdCarga]=useState<string|null>(null);
 const [loading,setLoading]=useState(false);
 const [guardando,setGuardando]=useState(false);
 const [error,setError]=useState<string|null>(null);
 useEffect(()=>{
  if(!open||idCarga)return;
  let vivo=true;setLoading(true);setError(null);
  void crmBackend.opcionesRegistroVoucherInicial(filtro,60).then(r=>{
   if(vivo){setOpciones(r);setPlanId('');}
  }).catch((e:unknown)=>{
   if(vivo){setOpciones(null);setError(e instanceof Error?e.message:'No se pudo listar iniciales.');}
  }).finally(()=>{if(vivo)setLoading(false);});
  return()=>{vivo=false;};
 },[open,filtro,idCarga]);
 const plan=useMemo(()=>opciones?.items.find(x=>x.id_plan_pago===Number(planId)),
  [opciones,planId]);
 const valor=Number(plan?.saldo_pendiente??0);
 const efectivo=opciones?.metodos.find(x=>x.idMetodoPago===Number(metodo))?.codigo==='EFECTIVO';
 const valido=Boolean(plan&&valor>0&&Number.isFinite(valor)
   &&valor<=plan.saldo_pendiente
   &&Math.abs(Math.round(valor*100)-valor*100)<1e-7
   &&metodo&&fechaOperacion
   &&fechaOperacion<=fechaHoy()
   &&(efectivo||(numeroOperacion.trim().length>=4&&archivo&&archivo.size>0&&archivo.size<=5242880
   &&archivo.name.length<=180&&mimes.includes(archivo.type))));
 const registrar=async(e:FormEvent<HTMLFormElement>)=>{
  e.preventDefault();
  if(guardando||(!idCarga&&!valido))return;
  setGuardando(true);setError(null);
  try{
   let cargaId=idCarga;
   if(!cargaId){
    if(!plan)throw new Error('Seleccione venta.');
    const evidencia=efectivo?await crearConstanciaEfectivoCuotas({venta:plan.codigo_venta,cliente:plan.comprador??'—',proyecto:plan.proyecto??'Proyecto no disponible',lote:plan.lote??'—',cuotas:[],centavos:Math.round(valor*100),moneda:plan.moneda??'PEN',cuenta:'Caja por verificar en Finanzas',fechaOperacion,concepto:'INICIAL'}):archivo;
    if(!evidencia)throw new Error('Adjunte comprobante.');
    const carga=await crmBackend.prepararCargaVoucherInicial({
     idVenta:plan.id_venta,idPlanPago:plan.id_plan_pago,monto:valor,
     idMetodoPago:Number(metodo),fechaOperacion,
     numeroOperacion:efectivo?null:numeroOperacion.trim(),
     nombreArchivo:evidencia.name,tipoMime:evidencia.type,tamanioBytes:evidencia.size
    });
    await crmBackend.subirArchivoVoucherCuota(carga,evidencia);
    cargaId=carga.idCarga;setIdCarga(cargaId);
   }
   const r=await crmBackend.registrarVoucherInicialPendiente(cargaId);
   toast.success(r.reutilizado?'Registro recuperado':'Voucher de inicial registrado',{
    description:'La evidencia ingresó a cobros de ventas; aún no se registra dinero.'
   });
   setIdCarga(null);setPlanId('');setMetodo('');
   setNumeroOperacion('');setArchivo(null);setBusqueda('');setFiltro('');
   onRegistrado();onClose();
  }catch(e:unknown){
   setError(e instanceof Error?e.message:'No se pudo registrar la inicial.');
  }finally{setGuardando(false);}
 };
 return <Modal open={open} onClose={()=>{if(!guardando)onClose();}}
   width="max-w-2xl" title="Registrar inicial de venta"
   description="Para ventas que todavía no tienen un cobro de inicial declarado.">
  <form className="space-y-4" onSubmit={e=>void registrar(e)}>
   <p className="rounded-lg bg-amber-50 p-3 text-xs text-amber-900">
    Se registra el saldo pendiente en la bandeja de Ventas. Los importes ya aplicados no se vuelven a cobrar.
   </p>
   {!idCarga&&<>
    <div className="flex items-end gap-2">
     <label className="flex-1 text-xs text-brand-700">Buscar código de venta o lote
      <input type="search" value={busqueda} maxLength={120}
       onChange={e=>setBusqueda(e.target.value)}
       onKeyDown={e=>{if(e.key==='Enter'){e.preventDefault();setFiltro(busqueda.trim());}}}
       placeholder="Código de venta o lote"
       className="mt-1 block w-full rounded-lg border border-brand-200 px-3 py-2"/>
     </label>
     <button type="button" onClick={()=>setFiltro(busqueda.trim())}
      disabled={loading} title="Buscar" className="rounded-lg border border-brand-200 px-3 py-2">
      <Search className="h-4 w-4"/>
     </button>
    </div>
    <label className="block text-xs text-brand-700">Venta con saldo de inicial pendiente
     <select required value={planId} disabled={loading}
      onChange={e=>setPlanId(e.target.value)}
      className="mt-1 block w-full rounded-lg border border-brand-200 bg-white px-3 py-2">
      <option value="">Seleccione venta y plan</option>
      {opciones?.items.map(x=><option key={x.id_plan_pago} value={x.id_plan_pago}>
        {x.codigo_venta} · {x.lote??'—'} · {x.comprador??'—'} · Saldo {currency(x.saldo_pendiente)}
      </option>)}
     </select>
     {!loading&&opciones?.items.length===0&&
      <span className="mt-1 block text-amber-700">
       No se encontraron iniciales exigibles para el filtro indicado.
      </span>}
    </label>
    {plan&&<div className="rounded-lg bg-slate-50 p-3 text-xs text-brand-700">
     <p className="font-semibold">{plan.comprador??'—'} · {plan.proyecto??'—'} · {plan.lote??'—'}</p>
     <p>Inicial pactada: <strong>{currency(plan.inicial_adicional_pactada)}</strong></p>
     <p>Abonada y aplicada: {currency(plan.inicial_abonada)}</p>
     <p>Saldo de inicial: <strong>{currency(plan.saldo_pendiente)}</strong></p>
     <p className="mt-1">Reserva ya acreditada en el plan (no volver a imputar):
      {' '}{currency(plan.reserva_ya_acreditada)}</p>
    </div>}
    <div className="grid gap-3 sm:grid-cols-2">
     <label className="text-xs text-brand-700">Importe del comprobante (S/)
      <input readOnly value={plan?currency(valor):''}
       className="mt-1 block w-full rounded-lg border border-brand-200 px-3 py-2"/>
     </label>
     <label className="text-xs text-brand-700">Método de pago
      <select required value={metodo} onChange={e=>setMetodo(e.target.value)}
       className="mt-1 block w-full rounded-lg border border-brand-200 bg-white px-3 py-2">
       <option value="">Seleccione</option>
       {opciones?.metodos.filter(x=>['EFECTIVO','TRANSFERENCIA','DEPOSITO','YAPE_PLIN'].includes(x.codigo)).map(x=><option key={x.idMetodoPago} value={x.idMetodoPago}>{x.nombre}</option>)}
      </select>
     </label>
     <label className="text-xs text-brand-700">Fecha bancaria
      <input required type="date" max={fechaHoy()} value={fechaOperacion}
       onChange={e=>setFechaOperacion(e.target.value)}
       className="mt-1 block w-full rounded-lg border border-brand-200 px-3 py-2"/>
     </label>
     <label className="text-xs text-brand-700">Número de operación (si existe)
      <input value={efectivo?'No aplica':numeroOperacion} readOnly={efectivo} maxLength={100}
       onChange={e=>setNumeroOperacion(e.target.value)}
       className="mt-1 block w-full rounded-lg border border-brand-200 px-3 py-2"/>
     </label>
    </div>
    {efectivo?<p className="rounded-lg border border-brand-100 p-3 text-xs">Se generará una declaración interna de efectivo; Finanzas verificará el ingreso en caja.</p>:<label className="block text-xs text-brand-700">
     Evidencia bancaria (PDF/JPG/PNG/WebP hasta 5 MiB)
     <input required type="file" accept=".pdf,.jpg,.jpeg,.png,.webp"
      onChange={e=>setArchivo(e.target.files?.[0]??null)}
      className="mt-1 block w-full rounded-lg border border-brand-200 px-3 py-2"/>
    </label>}
   </>}
   {idCarga&&<div className="rounded-lg border border-amber-200 bg-amber-50 p-3 text-xs">
     El archivo ya se cargó. Reintente registrar usando el mismo identificador:
     no se generará otro pago.
     <button type="button" disabled={guardando} onClick={()=>setIdCarga(null)}
       className="mt-1 block font-semibold underline">
       Descartar intento y preparar una carga nueva
     </button>
   </div>}
   {error&&<p role="alert" className="flex items-start gap-2 rounded-lg bg-rose-50 p-3 text-xs text-rose-800">
     <AlertCircle className="h-4 w-4 shrink-0"/>{error}
   </p>}
   <div className="flex justify-end gap-2 border-t border-brand-100 pt-3">
    <button type="button" disabled={guardando} onClick={onClose}
     className="rounded-lg border border-brand-200 px-4 py-2 text-xs">Cancelar</button>
    <button type="submit" disabled={guardando||(!idCarga&&!valido)}
     className="inline-flex items-center gap-2 rounded-lg bg-brand-900 px-4 py-2 text-xs font-semibold text-white disabled:opacity-40">
     <FilePlus2 className="h-4 w-4"/>
     {guardando?'Registrando…':idCarga?'Reintentar registro':'Cargar y registrar pendiente'}
    </button>
   </div>
  </form>
 </Modal>;
}
