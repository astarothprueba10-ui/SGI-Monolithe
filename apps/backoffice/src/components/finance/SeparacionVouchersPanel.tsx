import { useEffect, useState } from 'react';
import { toast } from 'sonner';
import { CheckCircleIcon, XCircleIcon, EyeIcon, AlertTriangleIcon, ArrowLeftIcon } from 'lucide-react';
import { Card } from '../ui/Card';
import { Button, IconButton } from '../ui/Button';
import { Select, Input } from '../ui/Field';
import { Table, TD, TH, TR } from '../ui/Table';
import { StatusBadge } from '../ui/Badge';
import { EmptyState } from '../ui/Feedback';
import { Modal } from '../ui/Modal';
import { Gate } from '../auth/PermissionRoute';
import { Pagination } from '../ui/Pagination';
import { FiltrosSeparacion,useFiltrosSeparacion } from './FiltrosSeparacion';
import { moneySeparacion, fechaSeparacion } from './separacionesFinanceFormat';
import { crmBackend, type CrmSeparacionVoucherItem, type CrmCuentasVenta } from '../../services/crmBackend';

type EstadoVoucher = 'TODOS' | 'PENDIENTE' | 'APROBADO' | 'RECHAZADO';
const PAGE_SIZE = 15;
export function SeparacionVouchersPanel({ estadoInicial = 'PENDIENTE', fijarEstado = false,onCambio }: { estadoInicial?: EstadoVoucher; fijarEstado?: boolean;onCambio?:()=>void } = {}) {
  const filtros=useFiltrosSeparacion();
  const [items, setItems] = useState<CrmSeparacionVoucherItem[]>([]);
  const [loading, setLoading] = useState(false);
  const [statusFilter, setStatusFilter] = useState<EstadoVoucher>(estadoInicial);
  const [search, setSearch] = useState('');
  const [searchApplied, setSearchApplied] = useState('');
  const [revision, setRevision] = useState(0);
  const [error, setError] = useState('');
  const [page, setPage] = useState(1);
  const [totalCount, setTotalCount] = useState(0);

  const [detalle, setDetalle] = useState<CrmSeparacionVoucherItem | null>(null);

  // Modal Rechazo
  const [rejectingItem, setRejectingItem] = useState<CrmSeparacionVoucherItem | null>(null);
  const [rejectMotive, setRejectMotive] = useState('');
  const [rejectNotes, setRejectNotes] = useState('');
  const [processingAction, setProcessingAction] = useState(false);
  const [observando,setObservando]=useState(false);

  // Modal Confirmar Aprobacion
  const [approvingItem, setApprovingItem] = useState<CrmSeparacionVoucherItem | null>(null);
  const [cuentas,setCuentas]=useState<CrmCuentasVenta|null>(null);
  const [cuenta,setCuenta]=useState('');
  const [confirmo,setConfirmo]=useState(false);
  const [errorCuenta,setErrorCuenta]=useState('');
  useEffect(()=>{
    setCuenta(approvingItem?.id_cuenta_declarada?String(approvingItem.id_cuenta_declarada):'');setConfirmo(false);setCuentas(null);setErrorCuenta('');
    if(!approvingItem)return;
    let vivo=true;
    void crmBackend.cuentasReceptorasVenta().then(r=>{if(vivo)setCuentas(r);}).catch(e=>{if(vivo)setErrorCuenta(e instanceof Error?e.message:'No se pudieron consultar cuentas.');});
    return()=>{vivo=false;};
  },[approvingItem?.id_voucher]);
  const tipoCuenta=approvingItem?.metodo_pago==='EFECTIVO'?'CAJA':approvingItem?.metodo_pago==='YAPE_PLIN'?'BILLETERA_DIGITAL':['TRANSFERENCIA','DEPOSITO'].includes(approvingItem?.metodo_pago??'')?'BANCO':null;
  const compatibles=(cuentas?.cuentas??[]).filter(c=>tipoCuenta!==null&&c.tipo===tipoCuenta&&(!approvingItem?.id_cuenta_declarada||c.idCuenta===approvingItem.id_cuenta_declarada));
  const cuentaValida=Boolean(approvingItem?.id_cuenta_declarada)&&compatibles.some(c=>c.idCuenta===Number(cuenta));

  useEffect(() => {
    const timer = window.setTimeout(() => {
      setPage(1);
      setSearchApplied(search.trim().slice(0,120));
    }, 350);
    return () => window.clearTimeout(timer);
  }, [search]);

  useEffect(() => {
    if(filtros.invalido){setItems([]);setTotalCount(0);setLoading(false);setError('');return;}
    let vigente = true;
    setLoading(true);
    setError('');
    void crmBackend.listarVouchersSeparacion({
      estado: statusFilter,
      busqueda: searchApplied || undefined,
      pagina: page,
      tamano: PAGE_SIZE,metodo:filtros.metodo,desde:filtros.desde,hasta:filtros.hasta,idProyecto:filtros.proyecto||undefined,idCuenta:filtros.cuenta||undefined
    }).then(res => {
      if (!vigente) return;
      filtros.setProyectos(res.proyectos??[]);filtros.setCuentas(res.cuentasFiltro??[]);
      const total = res?.total ?? 0;
      setTotalCount(total);
      const ultima = Math.max(1, Math.ceil(total / PAGE_SIZE));
      if (page > ultima) { setPage(ultima); return; }
      setItems(res?.items ?? []);
    }).catch((err: unknown) => {
      if (!vigente) return;
      const msg = err instanceof Error ? err.message : 'Error al consultar vouchers.';
      toast.error('No se pudieron cargar los comprobantes.', { description: msg });
      setItems([]);
      setTotalCount(0);
      setError(msg);
    }).finally(() => { if (vigente) setLoading(false); });
    return () => { vigente = false; };
  }, [statusFilter, page, searchApplied, revision,filtros.metodo,filtros.desde,filtros.hasta,filtros.proyecto,filtros.cuenta,filtros.invalido]);

  const handleViewReceipt = async (item: CrmSeparacionVoucherItem) => {
    try {
      const enlace = await crmBackend.prepararLecturaVoucherSeparacion(item.id_voucher);
      if (enlace?.urlDescarga) {
        window.open(enlace.urlDescarga, '_blank', 'noopener,noreferrer');
      } else {
        toast.error('No se pudo obtener el enlace de lectura.');
      }
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Error de visualizacion.';
      toast.error('Error al abrir comprobante', { description: msg });
    }
  };

  const handleApprove = async () => {
    if (!approvingItem || !confirmo || !cuentaValida || processingAction) return;
    setProcessingAction(true);
    try {
      const resultado=await crmBackend.revisarVoucherSeparacion(approvingItem.id_voucher, {
        aprobar: true,idCuentaFinanciera:Number(cuenta)
      });
      toast.success('Cobro confirmado', {
        description: resultado?.message || 'Abono confirmado.'
      });
      setApprovingItem(null);
      setRevision(n => n + 1);onCambio?.();
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Error al aprobar comprobante.';
      toast.error('Error al aprobar', { description: msg });
    } finally {
      setProcessingAction(false);
    }
  };

  const handleReject = async () => {
    if (!rejectingItem) return;
    if (processingAction || !rejectMotive.trim() || rejectMotive.trim().length < (observando?10:5)) {
      toast.error('Debe indicar un motivo claro de rechazo (minimo 5 caracteres).');
      return;
    }
    setProcessingAction(true);
    try {
      if(observando&&!rejectingItem.id_grupo){
        await crmBackend.observarSeparacionIndividual(rejectingItem.id_voucher,rejectMotive);
        toast.success('Separación observada; se conserva la reserva.');
        setRejectingItem(null);setRejectMotive('');setRejectNotes('');setRevision(n=>n+1);onCambio?.();
        window.dispatchEvent(new Event('sgi:financiamiento-alertas-actualizadas'));return;
      }
      const resultado=await crmBackend.revisarVoucherSeparacion(rejectingItem.id_voucher, {
        aprobar: false,
        motivo: rejectMotive.trim(),
        observaciones: rejectNotes.trim() || undefined
      });
      toast.success('Comprobante rechazado', {
        description: resultado?.message || 'Comprobante rechazado.'
      });
      setRejectingItem(null);
      setRejectMotive('');
      setRejectNotes('');
      setRevision(n => n + 1);onCambio?.();
    } catch (err: unknown) {
      const msg = err instanceof Error ? err.message : 'Error al rechazar comprobante.';
      toast.error('Error al rechazar', { description: msg });
    } finally {
      setProcessingAction(false);
    }
  };

  return (
    <div className="space-y-4">
      {/* Filtros */}
      <Card className="p-4">
        <FiltrosSeparacion f={filtros} mostrarCuenta fechaLabel="Carga"
          search={search} onSearchChange={setSearch}
          searchLabel="Buscar comprobantes de separación" placeholder="Buscar por cliente, lote, operación o código..."
          onChange={()=>setPage(1)}
          onReset={()=>{setSearch('');setSearchApplied('');setStatusFilter(estadoInicial);setPage(1);setRevision(n=>n+1);}}
          estado={!fijarEstado?<Select className="w-full sm:w-[190px] sm:shrink-0" aria-label="Estado del comprobante"
            value={statusFilter} onChange={e=>{setStatusFilter(e.target.value as EstadoVoucher);setPage(1);}}>
            <option value="TODOS">Todos los estados</option>
            <option value="PENDIENTE">Por revisar</option>
            <option value="APROBADO">Aprobados</option>
            <option value="RECHAZADO">Rechazados</option>
          </Select>:undefined}/>
      </Card>

      {/* Tabla de Vouchers */}
      <Card>
        {loading ? (
          <div className="py-12 text-center text-xs text-brand-500">
            Cargando comprobantes de separacion...
          </div>
        ) : error ? (<p role="alert" className="p-5 text-sm text-rose-700">{error}</p>) : items.length === 0 ? (
          <EmptyState
            title="Sin comprobantes para esta consulta"
            description="No existen comprobantes con los filtros seleccionados."
          />
        ) : (
          <Table showOverflowHint={false} columnWidths={[105,215,125,220,145,150,110,120,88]}
            head={<><TH>Fecha de carga</TH><TH>Comprobante / cliente</TH><TH>Separación</TH><TH>Proyecto / lote</TH><TH>Método / operación</TH><TH>Cuenta receptora</TH><TH align="right">Importe</TH><TH>Estado</TH><TH align="center">Acción</TH></>}>
            {items.map(row => (<TR key={row.id_voucher}>
                <TD className="whitespace-nowrap">{fechaSeparacion(row.fecha_carga)}</TD>
                <TD><p className="break-all font-semibold text-brand-900">{row.codigo_voucher}</p><p className="text-xs text-brand-500">{row.nombre_cliente}</p></TD>
                <TD><p className="font-medium">{row.codigo_reserva}</p>{row.id_grupo&&<p className="text-xs text-brand-500">Operación acumulada</p>}</TD>
                <TD><p>{row.proyecto??'—'}</p><p className="text-xs text-brand-500">{row.lotes_grupo || row.codigo_lote || `Lote #${row.id_lote}`}</p></TD>
                <TD><p>{row.nombre_metodo_pago || row.metodo_pago}</p><p className="text-xs text-brand-500">{row.metodo_pago==='EFECTIVO'?'No aplica':row.numero_operacion||'—'}</p></TD>
                <TD>{row.cuenta_receptora??'Sin cuenta registrada'}</TD><TD align="right" className="font-semibold whitespace-nowrap">{moneySeparacion(row.monto)}</TD>
                <TD><StatusBadge status={row.estado_voucher==='PENDIENTE'?'Por revisar':row.estado_voucher==='APROBADO'?'Aprobado':'Rechazado'} className={row.estado_voucher==='PENDIENTE'?'bg-amber-50 text-amber-800 border-amber-200':''}/></TD>
                <TD align="center"><IconButton icon={EyeIcon} label="Ver detalle del comprobante de separación" className="border-brand-200 bg-white text-brand-700" onClick={()=>setDetalle(row)}/></TD>
              </TR>
            ))}
          </Table>
        )}

        {!loading && !error && <Pagination page={page} pageSize={PAGE_SIZE} total={totalCount} onPageChange={setPage}/>}

      </Card>

      <Modal open={detalle!==null} onClose={()=>setDetalle(null)} width="max-w-xl"
        title="Detalle del cobro de separación" description={detalle?.codigo_voucher}
        footer={<div className="flex flex-wrap items-center justify-end gap-2">
          <Button variant="secondary" onClick={()=>setDetalle(null)}>Cerrar</Button>
          {detalle?.estado_voucher==='PENDIENTE'&&detalle.activo!==false&&<Gate permission="finance.edit">
            {!detalle.id_grupo&&!detalle.observado&&<Button variant="secondary" icon={AlertTriangleIcon} onClick={()=>{setObservando(true);setRejectingItem(detalle);setRejectMotive('');setRejectNotes('');setDetalle(null);}}>Observar</Button>}
            <Button variant="danger" icon={XCircleIcon} onClick={()=>{setObservando(false);setRejectingItem(detalle);setRejectMotive('');setRejectNotes('');setDetalle(null);}}>{detalle.id_grupo?'Observar abono':'Rechazar'}</Button>
            {!detalle.observado&&<Button variant="primary" icon={CheckCircleIcon} onClick={()=>{setApprovingItem(detalle);setDetalle(null);}}>Confirmar cobro</Button>}
          </Gate>}
        </div>}>
        {detalle&&<div className="space-y-4">
          <div className="flex flex-wrap items-center justify-between gap-2">
            <p className="text-lg font-semibold text-brand-900">{moneySeparacion(detalle.monto)}</p>
            <StatusBadge status={detalle.activo===false?'Histórico':detalle.observado?'Observado':detalle.estado_voucher==='PENDIENTE'?'Por revisar':detalle.estado_voucher==='APROBADO'?'Aprobado':'Rechazado'} className={detalle.estado_voucher==='PENDIENTE'?'bg-amber-50 text-amber-800 border-amber-200':''}/>
          </div>
          <dl className="grid grid-cols-1 gap-3 text-sm sm:grid-cols-2">
            <div><dt className="text-xs text-brand-500">Cliente</dt><dd className="font-medium text-brand-900">{detalle.nombre_cliente}</dd></div>
            <div><dt className="text-xs text-brand-500">Separación</dt><dd>{detalle.codigo_reserva}</dd></div>
            <div><dt className="text-xs text-brand-500">Proyecto / lote</dt><dd>{detalle.proyecto??'—'} · {detalle.lotes_grupo || detalle.codigo_lote || '—'}</dd></div>
            <div><dt className="text-xs text-brand-500">Método / operación</dt><dd>{detalle.nombre_metodo_pago || detalle.metodo_pago} · {detalle.metodo_pago==='EFECTIVO'?'No aplica':detalle.numero_operacion||'—'}</dd></div>
          </dl>
          <p className="text-xs text-brand-600">Cuenta receptora: {detalle.cuenta_receptora??'Sin cuenta registrada'}</p>
          <Button variant="secondary" icon={EyeIcon} onClick={()=>void handleViewReceipt(detalle)}>Ver comprobante original</Button>
        </div>}
      </Modal>

      {/* Modal Confirmar Aprobacion */}
      <Modal
        open={approvingItem !== null}
        onClose={() => {if(!processingAction)setApprovingItem(null);}}
        title="Confirmar cobro de separación"
        description="Verifica la evidencia y el ingreso real en la cuenta seleccionada."
        footer={
          <div className="flex justify-end gap-2">
            <Button variant="secondary" icon={ArrowLeftIcon} disabled={processingAction} onClick={() => {setDetalle(approvingItem);setApprovingItem(null);}}>
              Volver
            </Button>
            <Button
              variant="primary"
              disabled={processingAction||!confirmo||!cuentaValida}
              onClick={handleApprove}
            >
              {processingAction ? 'Procesando...' : 'Confirmar cobro'}
            </Button>
          </div>
        }
      >
        {approvingItem && (
          <div className="space-y-3 text-xs text-brand-800">
            <p><span className="font-semibold text-brand-950">Cliente:</span> {approvingItem.nombre_cliente}</p>
            <p><span className="font-semibold text-brand-950">Lote:</span> {approvingItem.lotes_grupo || approvingItem.codigo_lote}</p>
            <p><span className="font-semibold text-brand-950">Monto:</span> {moneySeparacion(approvingItem.monto)}</p>
            <p><span className="font-semibold text-brand-950">Fecha registrada:</span> {approvingItem.fecha_operacion?fechaSeparacion(approvingItem.fecha_operacion):"No registrada"}</p>
             {!approvingItem.id_cuenta_declarada&&<p className="text-amber-700">Falta la cuenta original. Solicita subsanación a Comercial.</p>}
             {!approvingItem.id_grupo&&!approvingItem.observado&&<Button variant="secondary" size="sm" icon={AlertTriangleIcon} disabled={processingAction} onClick={()=>{setObservando(true);setRejectingItem(approvingItem);setRejectMotive("");setRejectNotes("");setApprovingItem(null);}}>Solicitar subsanación</Button>}
             <p><span className="font-semibold text-brand-950">Metodo:</span> {approvingItem.nombre_metodo_pago || approvingItem.metodo_pago} {approvingItem.numero_operacion ? `(OP: ${approvingItem.numero_operacion})` : ''}</p>
            <label className="block text-xs">Cuenta receptora
              <Select value={cuenta} disabled onChange={e=>setCuenta(e.target.value)}>
                <option value="">Seleccionar cuenta real</option>
                {compatibles.map(c=><option key={c.idCuenta} value={c.idCuenta}>{c.nombre} · {c.moneda}</option>)}
              </Select>
            </label>
            {errorCuenta&&<p role="alert" className="text-rose-700">{errorCuenta}</p>}
            {cuentas&&compatibles.length===0&&<p className="text-amber-800">No hay cuenta receptora real compatible. Configúrala en Financiamiento y pagos.</p>}
            <label className="flex items-start gap-2"><input type="checkbox" checked={confirmo} onChange={e=>setConfirmo(e.target.checked)}/> Confirmo que revisé la evidencia y verifiqué el ingreso en esta cuenta.</label>
            <div className="p-3 bg-emerald-50 border border-emerald-200 rounded-lg text-emerald-900">
              {approvingItem.id_grupo?'Se confirma este abono. Las separaciones pasan a VIGENTE cuando todos los abonos se aprueban y no han vencido.':'Se registra el ingreso y se confirma el pago. Si la separación venció, no se reactiva; en caso contrario pasa a VIGENTE.'}
            </div>
          </div>
        )}
      </Modal>

      {/* Modal Rechazo */}
      <Modal
        open={rejectingItem !== null}
        onClose={() => setRejectingItem(null)}
        title={observando?'Observar comprobante de separación':rejectingItem?.id_grupo?'Observar abono de separación':'Rechazar comprobante de separación'}
        description={observando?'El lote conserva la reserva y su plazo original; Comercial debe subsanar.':rejectingItem?.id_grupo?'Se rechaza este abono. Los lotes quedarán retenidos para revisión de la operación completa.':'Se anulará el pago y cancelará la separación, según las reglas vigentes.'}
        footer={
          <div className="flex justify-end gap-2">
            <Button variant="secondary" onClick={() => setRejectingItem(null)}>
              Cancelar
            </Button>
            <Button
              variant="danger"
              disabled={processingAction || !rejectMotive.trim() || rejectMotive.trim().length < (observando?10:5)}
              onClick={handleReject}
            >
              {processingAction ? 'Procesando...' : observando||rejectingItem?.id_grupo?'Registrar observación':'Confirmar rechazo'}
            </Button>
          </div>
        }
      >
        {rejectingItem && (
          <div className="space-y-3 text-xs">
            <div>
              <label className="mb-1 block font-medium text-brand-700">
                {observando?'Motivo de observación (mínimo 10 caracteres)':'Motivo de la decisión (mínimo 5 caracteres)'}
              </label>
              <Input
                type="text"
                placeholder="Ej: Monto incompleto, constancia ilegible, operacion no habida..."
                value={rejectMotive}
                onChange={(e) => setRejectMotive(e.target.value)}
              />
            </div>
            <div>
              <label className="mb-1 block font-medium text-brand-700">
                Observaciones adicionales (Opcional)
              </label>
              <Input
                type="text"
                placeholder="Detalle para auditoria interna..."
                value={rejectNotes}
                onChange={(e) => setRejectNotes(e.target.value)}
              />
            </div>
            <div className="p-3 bg-rose-50 border border-rose-200 rounded-lg text-rose-900">
              {observando?'La observación no invalida el pago ni reconoce dinero. Se conserva el plazo de la reserva.':rejectingItem.id_grupo?'El voucher pasará a RECHAZADO y este pago a ANULADO. No se liberarán automáticamente los lotes ni se anularán los demás abonos.':'El voucher pasa a RECHAZADO, el pago a ANULADO y la separación a CANCELADA.'}
            </div>
          </div>
        )}
      </Modal>
    </div>
  );
}

