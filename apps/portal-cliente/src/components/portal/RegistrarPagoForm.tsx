import { useEffect,useRef,useState } from 'react';
import type { FormEvent } from 'react';
import { CheckCircle2Icon, FileUpIcon, ShieldCheckIcon, CalendarClock, ArrowRight } from 'lucide-react';
import { Card, CardHeader } from '../ui/Card';
import { Button } from '../ui/Button';
import {fechaDMY,modalidadCuota,siguienteCuota,inicioPagoCuota} from '../../utils/secuenciaCuotas';
import {SeleccionarCuenta,variantesCuenta} from './CuentasParaPago';
import {crearDeclaracionEfectivo} from '../../utils/declaracionEfectivo';
import type {ResumenPagoRecibido} from '../../types/portal-vouchers';
import { portalCorePost } from '../../lib/portalCoreApi';
import { supabase } from '../../lib/supabase';
import type {
  DestinoVoucher, PortalCargaVoucher, PortalMetodoPago, PortalCuentaReceptora,
  PortalOpcionOperacion, PortalPrepararVoucherInput, PortalRegistroVoucher
} from '../../types/portal-vouchers';
import { formatCurrency } from '../../utils/format';

const MAX_BYTES = 5 * 1024 * 1024;
const MIMES = ['application/pdf', 'image/jpeg', 'image/png', 'image/webp'];
function fechaHoyPeru(): string {
  const partes = new Intl.DateTimeFormat('en-US', {
    timeZone: 'America/Lima', year: 'numeric', month: '2-digit', day: '2-digit'
  }).formatToParts(new Date());
  const valor = (tipo: string) => partes.find(p => p.type === tipo)?.value ?? '';
  return `${valor('year')}-${valor('month')}-${valor('day')}`;
}

export function RegistrarPagoForm({ operaciones, metodos, onRegistrado, reintento, onBloqueoCambio, actualizando = false, tipoPago, cuentas = [], onPagoRecibido, onAdelantarCuota }: {
  operaciones: PortalOpcionOperacion[];
  metodos: PortalMetodoPago[];
  onRegistrado: () => void;
  reintento?:{idVenta:number;destino:DestinoVoucher;idCuota:number|null;motivo:string};
  onBloqueoCambio?:(bloqueado:boolean)=>void;
  actualizando?: boolean;
  tipoPago?: 'CUOTA'|'INICIAL'|'ADELANTO';
  cuentas?: PortalCuentaReceptora[];
  onPagoRecibido?:(r:ResumenPagoRecibido)=>void;
  onAdelantarCuota?:()=>void;
}) {
  const [ventaElegida, setVentaElegida] = useState(reintento?String(reintento.idVenta):'');
  const [destinoSolicitado, setDestino] = useState<DestinoVoucher>(reintento?.destino??(tipoPago==='INICIAL'?'INICIAL':'CUOTA'));
  const [cuotaElegida, setCuotaElegida] = useState(()=>reintento?.idCuota?String(reintento.idCuota):tipoPago==='CUOTA'||tipoPago==='ADELANTO'?String(siguienteCuota(operaciones[0]?.cuotas??[])?.idCuota??''):'');
  const [monto, setMonto] = useState('');
  const [metodo, setMetodo] = useState('');
  const [cuenta,setCuenta]=useState('');
  const [fecha, setFecha] = useState(reintento?'':fechaHoyPeru());
  const [numero, setNumero] = useState('');
  const [archivo, setArchivo] = useState<File | null>(null);
  const [ocupado, setOcupado] = useState(false);
  const enCurso = useRef(false);
  const [error, setError] = useState<string | null>(null);
  const [exito, setExito] = useState(false);
  const resumenPendiente=useRef<Omit<ResumenPagoRecibido,'idVoucher'|'estado'>|null>(null);
  const [pendiente, setPendiente] = useState<{ idCarga: string; destino: DestinoVoucher } | null>(null);

  useEffect(()=>{onBloqueoCambio?.(ocupado||!!pendiente);},[ocupado,pendiente,onBloqueoCambio]);
  const elegibles = operaciones.filter(o =>
    o.planActivo && (o.cuotas.some(c => c.saldo > 0) || o.saldoInicial > 0));
  const operacion = elegibles.find(o => String(o.idVenta) === ventaElegida)
    ?? (reintento?null:elegibles[0]??null);
  const siguiente=siguienteCuota(operacion?.cuotas??[]);
  const modoCuota=siguiente?modalidadCuota(siguiente,fechaHoyPeru()):null;
  const cuotasDisponibles=siguiente&&(!tipoPago||tipoPago===modoCuota)?[siguiente]:[];
  const cuota = cuotasDisponibles.find(c => String(c.idCuota) === cuotaElegida)
    ?? (reintento || cuotaElegida ? null : cuotasDisponibles[0] ?? null);
  const tieneInicial = (operacion?.saldoInicial ?? 0) > 0;
  // Un reintento nunca cambia de destino; el formulario general elige un destino con saldo.
  const destino: DestinoVoucher = reintento ? destinoSolicitado
    : destinoSolicitado === 'CUOTA' && !cuotasDisponibles.length && tieneInicial ? 'INICIAL'
    : destinoSolicitado === 'INICIAL' && !tieneInicial && cuotasDisponibles.length ? 'CUOTA'
    : destinoSolicitado;
  const destinoFinal=tipoPago==='INICIAL'?'INICIAL':tipoPago?'CUOTA':destino;
  const saldo = destinoFinal === 'CUOTA' ? (cuota?.saldo ?? 0) : (operacion?.saldoInicial ?? 0);
  const montoEfectivo=destinoFinal==='CUOTA'?saldo.toFixed(2):monto;
  const cuentaSeleccionada=cuentas.flatMap(variantesCuenta).find(c=>c.clave===cuenta)?.cuenta;
  const cuentaValida=!!cuentaSeleccionada?.metodos.includes(Number(metodo));
  const efectivo=metodos.some(m=>String(m.idMetodoPago)===metodo&&m.codigo==='EFECTIVO');
  const puedeCargar = !!operacion && saldo > 0 && metodos.length > 0;

  async function registrar(e: FormEvent<HTMLFormElement>) {
    e.preventDefault();
    if (enCurso.current || ocupado || exito || (!pendiente && (!puedeCargar || actualizando))) return;
    enCurso.current = true;
    setError(null);
    setExito(false);
    setOcupado(true);
    onBloqueoCambio?.(true);
    try {
      let cargaPendiente = pendiente;
      if (!cargaPendiente) {
        if (!operacion) return;
        const cantidad = Number(montoEfectivo);
        if (!Number.isFinite(cantidad) || !/^\d+(\.\d{1,2})?$/.test(montoEfectivo)
            || cantidad <= 0 || cantidad > saldo) {
          throw new Error('Ingrese un importe válido, hasta ' + formatCurrency(saldo) + '.');
        }
        if (!metodos.some(m => String(m.idMetodoPago) === metodo)) {
          throw new Error('Seleccione el medio de pago utilizado.');
        }
        if (!cuentaValida) throw new Error('Selecciona la cuenta receptora utilizada.');
        if (!fecha || fecha > fechaHoyPeru()) {
          throw new Error('Seleccione la fecha real de la operación.');
        }
        const cuentaElegida=cuentaSeleccionada!;
        const concepto=destinoFinal==='CUOTA'?'Cuota '+cuota?.numero:'Inicial adicional';
        const documento=archivo??(efectivo?crearDeclaracionEfectivo({venta:operacion.codigoVenta,concepto,monto:cantidad,cuenta:cuentaElegida.entidad,fecha}):null);
        if (!documento || !MIMES.includes(documento.type)
            || documento.size < 1 || documento.size > MAX_BYTES
            || !documento.name.trim() || documento.name.length > 180) {
          throw new Error('Seleccione un PDF, JPG, PNG o WebP de máximo 5 MiB.');
        }
        if (numero.trim().length > 100) {
          throw new Error('El número de operación no puede superar 100 caracteres.');
        }

        resumenPendiente.current={idVenta:operacion.idVenta,codigoVenta:operacion.codigoVenta,concepto,lote:(operacion.manzana?'Manzana '+operacion.manzana+' · ':'')+'Lote '+operacion.numeroLote,monto:cantidad,medio:metodos.find(m=>String(m.idMetodoPago)===metodo)?.nombre??'',cuenta:cuentaElegida.nombre,fecha,ensayo:!!cuentaElegida.esEnsayo};
        const solicitud: PortalPrepararVoucherInput = {
          idVenta: operacion.idVenta, destino:destinoFinal,
          idCuota: destinoFinal === 'CUOTA' ? cuota?.idCuota ?? null : null,
          monto: cantidad, idMetodoPago: Number(metodo), idCuenta:cuentaElegida.idCuenta,
          tipoPago:destinoFinal==='INICIAL'?'INICIAL':modoCuota??'CUOTA',
          fechaOperacion: fecha, numeroOperacion: efectivo?null:numero.trim() || null,
          nombreArchivo: documento.name, tipoMime: documento.type,
          tamanioBytes: documento.size
        };
        const carga = await portalCorePost<PortalCargaVoucher>(
          '/portal-cliente/vouchers/preparar-carga', { ...solicitud });
        if (carga.bucket !== 'vouchers-ventas-private'
            || carga.tipoMime !== documento.type || carga.maxBytes < documento.size) {
          throw new Error('La autorización de carga no corresponde al archivo.');
        }
        const url = new URL(carga.urlCarga);
        if (url.protocol !== 'https:' || !url.hostname.endsWith('.supabase.co')
            || !url.pathname.endsWith('/' + carga.claveArchivo)) {
          throw new Error('La URL de carga del comprobante no es segura.');
        }
        const token = url.searchParams.get('token');
        if (!token) throw new Error('No se recibió la autorización de carga.');
        const { error: errorSubida } = await supabase.storage
          .from(carga.bucket)
          .uploadToSignedUrl(carga.claveArchivo, token, documento, {
            contentType: documento.type, upsert: false
          });
        if (errorSubida) throw new Error('No se pudo subir el archivo: ' + errorSubida.message);
        cargaPendiente = { idCarga: carga.idCarga, destino:destinoFinal };
        setPendiente(cargaPendiente);
      }
      const resultado = await portalCorePost<PortalRegistroVoucher>(
        '/portal-cliente/vouchers/registrar?destino=' + encodeURIComponent(cargaPendiente.destino),
        { idCarga: cargaPendiente.idCarga });
      if (resultado.estadoVoucher !== 'PENDIENTE' && !resultado.reutilizado) {
        throw new Error('Respuesta de registro inesperada.');
      }
      setPendiente(null);
      setArchivo(null);
      setMonto('');
      setNumero('');
      setExito(true);
      if(resumenPendiente.current)onPagoRecibido?.({...resumenPendiente.current,idVoucher:resultado.idVoucher,estado:resultado.estadoVoucher});
      onRegistrado();
    } catch (e: unknown) {
      setError(e instanceof Error ? e.message : 'No se pudo presentar el comprobante.');
    } finally {
      enCurso.current = false;
      setOcupado(false);
    }
  }

  // No mostrar un formulario vacío ni cambiar el destino de una carga existente.
  if(tipoPago==='CUOTA'&&!reintento&&siguiente&&modoCuota==='ADELANTO'&&!ocupado&&!pendiente&&!exito){
    return <Card as="section"><CardHeader title="Próximo pago de cuota" description="Consulta cuándo se habilita tu próxima mensualidad." icon={<CalendarClock className="h-5 w-5 text-brass-600"/>}/>
      <div className="space-y-4 p-5">
        <div className="flex flex-wrap items-center justify-between gap-4 rounded-xl border border-slateux-200 bg-slateux-50 p-4">
          <div className="space-y-1"><p className="text-xs font-semibold text-slateux-600">Próxima cuota disponible</p><p className="text-xl font-bold text-ink-800">Cuota {siguiente.numero}</p><p className="text-sm text-slateux-600">Vencimiento: {fechaDMY(siguiente.fechaVencimiento)}</p><p className="text-sm font-semibold text-ink-800">Pago habilitado desde el {fechaDMY(inicioPagoCuota(siguiente.fechaVencimiento))}</p></div>
          <div className="rounded-xl bg-white px-4 py-3 text-right"><p className="text-xs text-slateux-600">Importe de la cuota</p><p className="text-2xl font-bold tabular-nums text-ink-800">{formatCurrency(siguiente.saldo)}</p></div>
        </div>
        <div role="status" className="flex flex-wrap items-center justify-between gap-3 rounded-xl border border-sky-200 bg-sky-50 p-4">
          <div className="flex-1"><p className="text-sm font-semibold text-ink-800">El pago de su cuota se habilita una semana antes de su fecha de corte.</p><p className="mt-1 text-sm text-slateux-600">Si desea adelantar su pago, presione aquí.</p></div>
          {onAdelantarCuota&&<Button type="button" disabled={actualizando} icon={<ArrowRight className="h-4 w-4"/>} onClick={onAdelantarCuota}>Adelantar cuota</Button>}
        </div>
      </div>
    </Card>;
  }
  return <Card as="section">
    <CardHeader title="Presentar comprobante"
      icon={<FileUpIcon className="h-[18px] w-[18px]" />}
      description="Completa los datos de tu transferencia y adjunta el comprobante." />
    <form onSubmit={e => void registrar(e)} className="space-y-4 p-5">
      {reintento&&<div className="rounded-field bg-danger-50 p-3 text-xs text-danger-700"><strong>Nuevo registro de comprobante</strong><p className="mt-1">Motivo anterior: {reintento.motivo}</p><p className="mt-2">Completa los datos reales y adjunta la evidencia correcta. No realices otra transferencia si el dinero ya fue enviado.</p></div>}
      {!puedeCargar && !pendiente && <p className="rounded-field bg-slateux-50 p-3 text-sm text-slateux-600">
        No hay un pago disponible en esta modalidad. Consulta la próxima cuota o el historial de pagos.
      </p>}
      <fieldset disabled={!puedeCargar || actualizando || ocupado || !!pendiente || exito} className="space-y-4 disabled:opacity-70">
        {!tipoPago&&<label className="block text-xs font-semibold text-slateux-600">Mi compra
          <select disabled={!!reintento} value={operacion?.idVenta ?? ''} onChange={e => {
            setVentaElegida(e.target.value); setCuotaElegida(''); setMonto('');
          }} className="mt-1 block w-full rounded-field border border-slateux-300 bg-white p-2.5 text-sm">
            {elegibles.map(o => <option key={o.idVenta} value={o.idVenta}>
              {o.codigoVenta} · {o.proyecto} · Lote {o.numeroLote}
            </option>)}
          </select>
        </label>}
        {!tipoPago&&<label className="block text-xs font-semibold text-slateux-600">Destino del pago
          <select disabled={!!reintento} value={destino} onChange={e => {
            setDestino(e.target.value as DestinoVoucher); setMonto('');
          }} className="mt-1 block w-full rounded-field border border-slateux-300 bg-white p-2.5 text-sm">
            <option value="CUOTA" disabled={!cuotasDisponibles.length}>Cuota de financiamiento</option>
            <option value="INICIAL" disabled={!tieneInicial}>Inicial adicional</option>
          </select>
        </label>}
        {destinoFinal==='CUOTA'&&<div className="rounded-xl border border-slateux-200 bg-white p-4"><p className="text-xs font-semibold text-slateux-600">Próxima cuota disponible</p>{cuota?<><p className="mt-1 text-lg font-bold text-ink-800">Cuota {cuota.numero}</p><p className="text-sm text-slateux-600">Vencimiento: {fechaDMY(cuota.fechaVencimiento)}</p></>:siguiente&&cuotaElegida&&String(siguiente.idCuota)!==cuotaElegida?<p className="mt-1 text-sm">La próxima cuota cambió mientras completabas el formulario. Regresa y vuelve a abrir el tipo de pago; no se reasignará tu comprobante automáticamente.</p>:siguiente?<p className="mt-1 text-sm">Cuota {siguiente.numero} · Vence {fechaDMY(siguiente.fechaVencimiento)}. {modoCuota==='ADELANTO'?'El pago regular se habilita el '+fechaDMY(inicioPagoCuota(siguiente.fechaVencimiento))+'. Puedes utilizar Adelanto de cuotas.':'Esta cuota corresponde al pago regular.'}</p>:<p className="mt-1 text-sm">No tienes otra cuota disponible. Revisa tus comprobantes.</p>}</div>}
        {destinoFinal==='CUOTA'?<div className="rounded-xl border border-brass-200 bg-brass-50/70 p-4"><p className="text-xs font-semibold text-slateux-600">Importe a pagar</p><p className="mt-1 text-2xl font-bold tabular-nums text-ink-800">{formatCurrency(saldo)}</p><p className="mt-1 text-xs text-slateux-600">Calculado automáticamente según el saldo de la cuota seleccionada.</p></div>:<label className="block text-xs font-semibold text-slateux-600">Importe presentado (S/)<input type="number" min="0.01" max={saldo} step="0.01" required value={montoEfectivo} onChange={e=>setMonto(e.target.value)} className="mt-1 block w-full rounded-field border border-slateux-300 p-2.5 text-sm"/></label>}
        <label className="block text-xs font-semibold text-slateux-600">Medio de pago
          <select value={metodo} onChange={e => {setMetodo(e.target.value);setCuenta('');setNumero('');setArchivo(null);}} required
            className="mt-1 block w-full rounded-field border border-slateux-300 bg-white p-2.5 text-sm">
            <option value="">Seleccione un medio</option>
            {metodos.filter(m=>cuentas.some(c=>c.metodos.includes(m.idMetodoPago))).map(m => <option value={m.idMetodoPago} key={m.idMetodoPago}>{m.nombre}</option>)}
          </select>
        </label>
        <SeleccionarCuenta cuentas={cuentas} metodo={metodo} value={cuenta} onChange={setCuenta}/>
        <label className="block text-xs font-semibold text-slateux-600">Fecha de operación
          <input type="date" required value={fecha} max={fechaHoyPeru()}
            onChange={e => setFecha(e.target.value)}
            className="mt-1 block w-full rounded-field border border-slateux-300 p-2.5 text-sm" />
        </label>
        {!efectivo&&<label className="block text-xs font-semibold text-slateux-600">Número de operación (si corresponde)
          <input type="text" maxLength={100} value={numero}
            onChange={e => setNumero(e.target.value)}
            className="mt-1 block w-full rounded-field border border-slateux-300 p-2.5 text-sm" />
        </label>}
        <label className="block text-xs font-semibold text-slateux-600">{efectivo?"Comprobante de efectivo (opcional)":"Archivo del voucher"}
          <input type="file" accept=".pdf,.jpg,.jpeg,.png,.webp" required={!pendiente&&!efectivo} key={metodo}
            onChange={e => setArchivo(e.currentTarget.files?.[0] ?? null)}
            className="mt-2 block w-full rounded-xl border border-dashed border-slateux-300 bg-slateux-50 p-4 text-sm text-slateux-600 file:mr-3 file:rounded-lg file:border-0 file:bg-ink-800 file:px-3 file:py-2 file:font-semibold file:text-white" />
        </label>
        {efectivo&&<p className="text-xs text-slateux-600">Si no adjuntas un archivo, generaremos una declaración de efectivo pendiente de verificación en caja.</p>}
      </fieldset>
      {pendiente && <p className="rounded-field border border-warn-200 bg-warn-50 p-3 text-xs text-warn-700">
        El archivo se subió correctamente, pero falta completar el registro. Reintente con el mismo comprobante.
      </p>}
      {error && <p role="alert" className="rounded-field bg-danger-50 p-3 text-sm text-danger-700">{error}</p>}
      {exito && <p role="status" className="flex gap-2 rounded-field bg-success-50 p-3 text-sm text-success-700">
        <CheckCircle2Icon className="h-4 w-4 shrink-0" />Comprobante recibido. En revisión por Finanzas; aún no reduce su saldo.
      </p>}
      <div className="flex flex-col items-end gap-2 text-right"><Button type="submit" disabled={ocupado || exito || (!pendiente && (!puedeCargar || actualizando || !cuentaValida))} loading={ocupado}
        icon={<ShieldCheckIcon className="h-4 w-4" />}>
        {pendiente ? 'Reintentar registro' : efectivo?'Registrar pago en efectivo':'Enviar voucher'}
      </Button>
      <p className="text-xs leading-relaxed text-slateux-500">
        Tu comprobante se revisará y el pago confirmado se reflejará en tu cronograma.
      </p></div>
    </form>
  </Card>;
}
