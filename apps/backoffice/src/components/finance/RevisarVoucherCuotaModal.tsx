import {useEffect,useState,type FormEvent} from 'react';
import {AlertTriangle,ArrowLeft,CheckCircle2,FileCheck2,XCircle} from 'lucide-react';
import {toast} from 'sonner';
import {Modal} from '../ui/Modal';
import {moneySeparacion} from './separacionesFinanceFormat';
import {crmBackend,type CrmVoucherCuotaItem,type CrmCuentasVenta} from '../../services/crmBackend';

type Decision='APROBAR'|'RECHAZAR'|'OBSERVAR';

export function RevisarVoucherCuotaModal({
  item,decision,onClose,onRevisado,onVolver,onObservar
}:{
  item:CrmVoucherCuotaItem|null;
  decision:Decision;
  onClose:()=>void;
  onRevisado:()=>void;
  onVolver?:()=>void; onObservar?:()=>void;
}){
  const [motivo,setMotivo]=useState('');
  const [observaciones,setObservaciones]=useState('');
  const [confirmo,setConfirmo]=useState(false);
  const [guardando,setGuardando]=useState(false);
  const [error,setError]=useState<string|null>(null);
  const [cuentas,setCuentas]=useState<CrmCuentasVenta|null>(null);
  const cuenta=item?.id_cuenta_declarada?String(item.id_cuenta_declarada):'';
  const [errorCuenta,setErrorCuenta]=useState('');
  useEffect(()=>{
    setCuentas(null);setErrorCuenta('');
    if(!item||decision!=='APROBAR')return;
    let activo=true;
    void crmBackend.cuentasReceptorasVenta().then(r=>{if(activo)setCuentas(r);}).catch(e=>{if(activo)setErrorCuenta(e instanceof Error?e.message:'No se pudieron consultar cuentas.');});
    return()=>{activo=false;};
  },[item?.id_voucher,item?.id_cuenta_declarada,decision]);
  useEffect(()=>{
    setMotivo('');setObservaciones('');setConfirmo(false);setError(null);
  },[item?.id_voucher,decision]);

  const aprobar=decision==='APROBAR';
  const observar=decision==='OBSERVAR';
  const tipoCuenta=item?.codigo_metodo==='EFECTIVO'?'CAJA':item?.codigo_metodo==='YAPE_PLIN'?'BILLETERA_DIGITAL': ['TRANSFERENCIA','DEPOSITO'].includes(item?.codigo_metodo??'')?'BANCO':null;
  const compatibles=(cuentas?.cuentas??[]).filter(c=>tipoCuenta!==null&&c.tipo===tipoCuenta&&c.moneda===item?.moneda);
  const cuentaValida=Boolean(item?.id_cuenta_declarada)&&compatibles.some(c=>c.idCuenta===Number(cuenta));
  const elegible=Boolean(item&&item.estado_voucher==='PENDIENTE'
    &&item.estado_pago==='REGISTRADO');
  const puedeGuardar=Boolean(elegible&&(!aprobar||item?.archivo_disponible&&!item.observacion_pendiente)&&(!observar||item?.subsanable_portal&&!item.observacion_pendiente)
    &&(aprobar?confirmo&&cuentaValida:motivo.trim().length>=(observar?10:5)&&motivo.trim().length<=(observar?250:255))
    &&observaciones.length<=500&&!guardando);

  const confirmar=async(e:FormEvent<HTMLFormElement>)=>{
    e.preventDefault();
    if(!item||!puedeGuardar)return;
    setGuardando(true);setError(null);
    try{
      if(observar){await crmBackend.observarVoucherPortal(item.id_voucher,motivo);toast.success('Subsanación solicitada al cliente. El pago se conserva pendiente.');onRevisado();onClose();return;}
      const r=await crmBackend.revisarVoucherCuota(item.id_voucher,{
        aprobar,motivo:aprobar?null:motivo.trim(),
        idCuentaFinanciera:aprobar?Number(cuenta):undefined,
        observaciones:observaciones.trim()||null
      });
      toast.success(r.reutilizado?'Decisión ya registrada':
        aprobar?'Comprobante aprobado':'Comprobante rechazado',{
        description:aprobar
          ?(r.resolucionAutomatica?'Cobro conciliado y aplicado automáticamente.':'Pago confirmado. Requiere revisión de aplicación.')
          :'Pago anulado con motivo registrado. No se afectó el saldo.'
      });
      onRevisado();
      onClose();
    }catch(err:unknown){
      setError(err instanceof Error?err.message:'No se pudo revisar el comprobante.');
    }finally{setGuardando(false);}
  };

  return <Modal
    open={item!==null}
    onClose={()=>{if(!guardando)onClose();}}
    width="max-w-2xl"
    title={observar?'Solicitar subsanación de datos':aprobar?'Confirmar cobro':'Rechazar comprobante'}
    description="Decisión de Finanzas con auditoría y control del revisor">
    {item&&<form className="space-y-4" onSubmit={e=>void confirmar(e)}>
      <div className="rounded-lg border border-brand-100 bg-slate-50 p-3 text-xs">
        <p className="font-semibold text-brand-900">{item.codigo_voucher}</p>
        <p className="mt-1 text-brand-700">
          {item.codigo_venta} · {item.nombre_cliente||'Titular no identificado'}
        </p>
        <p className="mt-1 text-brand-700">Pago: {item.codigo_pago}
          {' · '}{item.metodo_pago}
        </p>
        <p className="mt-1 text-brand-600">Fecha registrada: {item.fecha_operacion?new Date(item.fecha_operacion).toLocaleDateString("es-PE",{timeZone:"America/Lima"}):"No registrada"}</p>
        {item.numero_operacion&&<p className="mt-1 text-brand-600">
          Referencia bancaria: {item.numero_operacion}
        </p>}
        <p className="mt-2 font-semibold text-brand-900">
          Monto declarado: {moneySeparacion(item.monto_pago,item.moneda)}
        </p>
        <p className="mt-1 text-brand-600">{item.cuotas?.length?'Cuotas: '+item.cuotas.map(c=>c.numero).join(', '):'Cuota: '+(item.numero_cuota??'—')}</p><p className="mt-1 text-brand-600">Documentos: {item.archivos?.length??1}</p>
      </div>

      {!elegible&&<p role="alert" className="flex items-start gap-2 rounded-lg bg-amber-50 p-3 text-xs text-amber-900">
        <AlertTriangle className="h-4 w-4 shrink-0"/>
        El voucher ya no está pendiente de revisión. Actualice la bandeja.
      </p>}
      {aprobar&&!item.archivo_disponible&&<p role="alert"
        className="flex items-start gap-2 rounded-lg bg-rose-50 p-3 text-xs text-rose-800">
        <AlertTriangle className="h-4 w-4 shrink-0"/>
        El archivo no está disponible en Storage. No es posible aprobarlo.
        Puede rechazarlo justificando el motivo correspondiente.
      </p>}
      {aprobar&&<label className="block text-xs text-brand-700">Cuenta receptora verificada
        <select required disabled value={cuenta} className="mt-1 block w-full rounded-lg border border-brand-200 px-3 py-2">
          <option value="">Sin cuenta declarada</option>
          {compatibles.map(c=><option key={c.idCuenta} value={c.idCuenta}>{c.nombre} · {c.moneda}</option>)}
        </select>
        {!item.id_cuenta_declarada&&<span className="block text-rose-700">No se registró cuenta receptora. Solicita al cliente corregir el comprobante; no se puede elegir otra cuenta al aprobar.</span>}
        {errorCuenta&&<span role="alert" className="block text-rose-700">{errorCuenta}</span>}
        {item.id_cuenta_declarada&&cuentas&&!cuentaValida&&<span className="block text-rose-700">La cuenta declarada ya no está disponible. No se puede conciliar en otra cuenta.</span>}
        {cuentas&&compatibles.length===0&&<span className="block text-amber-800">No existe una cuenta real compatible. Configúrala en Financiamiento y pagos.</span>}
      </label>}
      {aprobar&&<div className="rounded-lg bg-amber-50 p-3 text-xs text-amber-900">
        <p>
          Revise todos los documentos desde el detalle y contraste el importe, titular y el ingreso real en la cuenta declarada.
          La declaración de efectivo o evidencia adjunta no acredita por sí sola el ingreso.
        </p>
        <label className="mt-3 flex items-start gap-2 font-medium">
          <input type="checkbox" checked={confirmo}
            onChange={e=>setConfirmo(e.target.checked)}
            className="mt-0.5"
          />
          Confirmo que revisé la evidencia y verifiqué el ingreso.
          El sistema registrará el ingreso y aplicará el importe al destino original.
        </label>
      </div>}
      {!aprobar&&<label className="block text-xs text-brand-700">
        {observar?'Motivo de subsanación (10 a 250 caracteres)':'Motivo de rechazo (obligatorio, 5 a 255 caracteres)'}
        <textarea required minLength={observar?10:5} maxLength={observar?250:255}
          rows={3} value={motivo} onChange={e=>setMotivo(e.target.value)}
          placeholder={observar&&item.codigo_metodo==='EFECTIVO'?'Indique qué fecha o caja debe corregirse; no solicite voucher bancario.':'Describa claramente la inconsistencia detectada'}
          className="mt-1 block w-full rounded-lg border border-brand-200 px-3 py-2"
        />
      </label>}

      {!observar&&<label className="block text-xs text-brand-700">
        Observaciones de Finanzas (opcional)
        <textarea maxLength={500} rows={2} value={observaciones}
          onChange={e=>setObservaciones(e.target.value)}
          placeholder="Detalle de la revisión documental y bancaria"
          className="mt-1 block w-full rounded-lg border border-brand-200 px-3 py-2"
        />
      </label>}
      {error&&<p role="alert" className="rounded-lg bg-rose-50 p-3 text-xs text-rose-800">
        {error}
      </p>}
      <div className="flex flex-wrap items-center justify-end gap-2 border-t border-brand-100 pt-4">
        <button type="button" disabled={guardando} onClick={onVolver??onClose}
          className="rounded-lg border border-brand-200 px-4 py-2 text-xs font-semibold text-brand-700 disabled:opacity-50">
          <ArrowLeft className="inline-block h-4 w-4 align-middle mr-1"/> Volver
        </button>
        {aprobar&&item.subsanable_portal&&!item.observacion_pendiente&&onObservar&&<button type="button" disabled={guardando} onClick={onObservar} className="rounded-lg border px-3 py-2 text-xs">Solicitar subsanación</button>}
        <button type="submit" disabled={!puedeGuardar}
          className={`inline-flex items-center gap-2 rounded-lg px-4 py-2 text-xs font-semibold text-white disabled:opacity-40 ${
            aprobar?'bg-brand-900':observar?'bg-brand-700':'bg-rose-700'
          }`}>
          {aprobar?<FileCheck2 className="h-4 w-4"/>:
            <XCircle className="h-4 w-4"/>}
          {guardando?'Guardando…':observar?'Solicitar corrección':aprobar?'Confirmar cobro':'Confirmar rechazo'}
        </button>
      </div>
      <p className="flex items-center gap-1 text-[11px] text-brand-500">
        <CheckCircle2 className="h-3.5 w-3.5"/>
        El sistema conserva una sola decisión auditada por voucher.
        La confirmación actualiza el saldo automáticamente; el rechazo no lo disminuye.
      </p>
    </form>}
  </Modal>;
}
