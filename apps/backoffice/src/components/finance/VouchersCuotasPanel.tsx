import {useEffect,useState} from 'react';
import {CheckCircle2,Eye,FileWarning,Plus,RefreshCw,XCircle} from 'lucide-react';
import {Button,IconButton} from '../ui/Button';
import {Modal} from '../ui/Modal';
import {SearchInput,Select} from '../ui/Field';
import {StatusBadge} from '../ui/Badge';
import {toast} from 'sonner';
import {crmBackend,type CrmVoucherCuotaItem} from '../../services/crmBackend';
import {moneySeparacion} from './separacionesFinanceFormat';
import {Pagination} from '../ui/Pagination';
import {Table,TD,TH,TR} from '../ui/Table';
import {useAuth} from '../../contexts/AuthContext';
import {NuevoVoucherCuotaModal} from './NuevoVoucherCuotaModal';
import {NuevoVoucherInicialModal} from './NuevoVoucherInicialModal';
import {RevisarVoucherCuotaModal} from './RevisarVoucherCuotaModal';

type Estado='TODOS'|'PENDIENTE'|'APROBADO'|'RECHAZADO';
const estados:Estado[]=['TODOS','PENDIENTE','APROBADO','RECHAZADO'];
const fecha=(valor:string)=>{
  const d=new Date(valor);
  return Number.isNaN(d.getTime())?'—':new Intl.DateTimeFormat('es-PE',{
    dateStyle:'short',timeZone:'America/Lima'
  }).format(d);
};

const PAGE_SIZE=15;
export function VouchersCuotasPanel({destino='TODOS'}:{destino?:'TODOS'|'CUOTA'|'INICIAL'|'HISTORICO'}={}) {
  const {can}=useAuth();
  const [nuevoAbierto,setNuevoAbierto]=useState(false);
  const [inicialAbierto,setInicialAbierto]=useState(false);
  const [detalle,setDetalle]=useState<CrmVoucherCuotaItem|null>(null);
  const [revisando,setRevisando]=useState<CrmVoucherCuotaItem|null>(null);
  const [decision,setDecision]=useState<'APROBAR'|'RECHAZAR'>('APROBAR');
  const [items,setItems]=useState<CrmVoucherCuotaItem[]>([]);
  const [estado,setEstado]=useState<Estado>('TODOS');
  const [busqueda,setBusqueda]=useState('');
  const [textoAplicado,setTextoAplicado]=useState('');
  const [pagina,setPagina]=useState(1);
  const [total,setTotal]=useState(0);
  const [cargando,setCargando]=useState(true);
  const [leyendo,setLeyendo]=useState<number|null>(null);
  const [error,setError]=useState<string|null>(null);
  const [revision,setRevision]=useState(0);

  useEffect(()=>{
    let activo=true;setCargando(true);setError(null);
    void crmBackend.listarVouchersCuotas({
      estado,busqueda:textoAplicado,pagina,tamano:PAGE_SIZE,destino
    }).then(r=>{
      if(activo){setItems(r.items);setTotal(r.total);if(pagina>r.paginas)setPagina(Math.max(1,r.paginas));}
    }).catch((err:unknown)=>{
      if(activo){setItems([]);setError(err instanceof Error?err.message:
        'No fue posible consultar los comprobantes de cuotas.');}
    }).finally(()=>{if(activo)setCargando(false);});
    return ()=>{activo=false;};
  },[estado,textoAplicado,pagina,revision,destino]);

  useEffect(()=>{const t=window.setTimeout(()=>{setPagina(1);setTextoAplicado(busqueda.trim());},350);return()=>window.clearTimeout(t);},[busqueda]);
  const abrir=async(item:CrmVoucherCuotaItem,idArchivo?:string)=>{
    if(leyendo!==null)return;
    setLeyendo(item.id_voucher);
    try{
      const r=idArchivo?await crmBackend.prepararLecturaArchivoCuotas(item.id_voucher,idArchivo):await crmBackend.prepararLecturaVoucherCuota(item.id_voucher);
      if(r.bucket!=='vouchers-ventas-private'||!r.urlDescarga)
        throw new Error('El archivo privado no está disponible.');
      const url=new URL(r.urlDescarga);
      if(url.protocol!=='https:')throw new Error('El enlace no es seguro.');
      window.open(url.href,'_blank','noopener,noreferrer');
    }catch(err:unknown){
      toast.error('No se pudo abrir el comprobante',{
        description:err instanceof Error?err.message:'Compruebe la existencia del archivo.'
      });
    }finally{setLeyendo(null);}
  };

  return <section className="rounded-xl border border-brand-100 bg-white p-4 sm:p-5"
    aria-label="Comprobantes de cuotas reales">
    <div className="flex flex-wrap items-start justify-between gap-3">
      <div>
        <h2 className="text-base font-bold text-brand-900">
          {destino==='INICIAL'?'Iniciales históricas':destino==='HISTORICO'?'Comprobantes históricos':destino==='CUOTA'?'Cobros de cuotas':'Comprobantes de financiamiento'}
        </h2>
        <p className="mt-1 text-xs text-brand-600">
          Verifica el comprobante y el ingreso. El sistema aplica el importe al destino registrado.
        </p>
      </div>
      <div className="flex flex-wrap gap-2">
        {destino!=='CUOTA'&&destino!=='HISTORICO'&&can('finance.create')&&<button type="button"
          onClick={()=>setInicialAbierto(true)}
          className="inline-flex items-center gap-1.5 rounded-lg border border-brand-200 px-3 py-2 text-xs font-semibold text-brand-800">
          <Plus className="h-4 w-4"/>Nuevo comprobante de inicial histórica
        </button>}
        {destino!=='INICIAL'&&destino!=='HISTORICO'&&can('finance.create')&&<button type="button"
          onClick={()=>setNuevoAbierto(true)}
          className="inline-flex items-center gap-1.5 rounded-lg bg-brand-900 px-3 py-2 text-xs font-semibold text-white">
          <Plus className="h-4 w-4"/>Nuevo comprobante de cuota
        </button>}
      </div>
    </div>
    <div className="mt-4 flex flex-wrap items-center gap-3">
      <SearchInput className="min-w-[220px] flex-1" value={busqueda} onChange={e=>setBusqueda(e.target.value)} placeholder="Comprobante, venta, pago o cliente..." aria-label="Buscar comprobantes"/>
      <Select className="w-full sm:w-[180px]" aria-label="Estado del comprobante" value={estado} onChange={e=>{setEstado(e.target.value as Estado);setPagina(1);}}>
        {estados.map(s=><option key={s} value={s}>{s==='TODOS'?'Todos los estados':s==='PENDIENTE'?'Por revisar':s==='APROBADO'?'Aprobados':'Rechazados'}</option>)}
      </Select>
      <IconButton icon={RefreshCw} label="Restablecer filtros y recargar" className="border-brand-200 bg-white" onClick={()=>{setEstado('TODOS');setBusqueda('');setTextoAplicado('');setPagina(1);setRevision(n=>n+1);}}/>
    </div>

    {cargando&&<p className="mt-4 text-xs text-brand-600">Consultando comprobantes…</p>}
    {error&&<p role="alert"
      className="mt-4 rounded-lg border border-rose-200 bg-rose-50 p-3 text-xs text-rose-800">
      {error}</p>}
    {!cargando&&!error&&items.length===0&&
      <p className="mt-4 rounded-lg border border-brand-100 p-4 text-xs text-brand-600">
        No existen comprobantes que coincidan con los filtros.
      </p>}
    {!cargando&&!error&&items.length>0&&
      <div className="mt-4 rounded-lg border border-brand-100">
        <Table showOverflowHint={false} columnWidths={[110,220,185,245,145,120,145,88]} head={<><TH>Fecha</TH><TH>Pago / cliente</TH><TH>Concepto / venta</TH><TH>Proyecto / lote</TH><TH>Método</TH><TH align="right">Importe</TH><TH>Estado</TH><TH align="center">Acción</TH></>}>
          {items.map(v=><TR key={v.id_voucher}>
            <TD>{fecha(v.fecha_carga)}</TD>
            <TD><p className="break-all font-semibold">{v.codigo_pago}</p><p className="text-xs text-brand-500">{v.nombre_cliente||'Sin titular identificado'}</p></TD>
            <TD><p>{v.tipo_destino==='INICIAL'?'Inicial adicional':v.tipo_destino==='CUOTA'?(v.cuotas&&v.cuotas.length>1?'Cuotas '+v.cuotas.map(c=>c.numero).join(', '):`Cuota ${v.numero_cuota??''}`):'Histórico'}</p><p className="text-xs text-brand-500">{v.codigo_venta}</p></TD>
            <TD><p>{v.proyecto??'—'}</p><p className="text-xs text-brand-500">{v.lote??'—'}</p></TD>
            <TD>{v.metodo_pago}</TD>
            <TD align="right" className="whitespace-nowrap font-semibold">{moneySeparacion(v.monto_pago,v.moneda)}</TD>
            <TD><span className={v.estado_voucher==='RECHAZADO'?'text-rose-700':v.estado_pago==='CONFIRMADO'&&v.conciliado&&Number(v.monto_aplicado)>=v.monto_pago?'text-emerald-700':'text-amber-800'}>
              {v.estado_voucher==='RECHAZADO'?'Rechazado':v.estado_voucher==='PENDIENTE'?'Por revisar':v.estado_pago==='CONFIRMADO'&&v.conciliado&&Number(v.monto_aplicado)>=v.monto_pago?'Procesado':'Requiere revisión'}
            </span>{!v.archivo_disponible&&<p className="text-xs text-amber-800"><FileWarning className="inline h-3 w-3"/> Sin archivo verificable</p>}</TD>
            <TD align="center"><IconButton icon={Eye} label="Ver detalle del cobro" className="border-brand-200 bg-white text-brand-700" onClick={()=>setDetalle(v)}/></TD>
            </TR>)}
        </Table>
      </div>}
    {!error&&!cargando&&<Pagination page={pagina} pageSize={PAGE_SIZE} total={total} onPageChange={setPagina}/>}
    <Modal open={detalle!==null} onClose={()=>setDetalle(null)} width="max-w-xl" title="Detalle del cobro" description={detalle?.codigo_pago}
      footer={<div className="flex flex-wrap justify-end gap-2"><Button variant="secondary" onClick={()=>setDetalle(null)}>Cerrar</Button>
        {detalle&&can('finance.edit')&&detalle.estado_voucher==='PENDIENTE'&&detalle.estado_pago==='REGISTRADO'&&detalle.tipo_destino!=='HISTORICO'&&<>
          <Button variant="danger" icon={XCircle} onClick={()=>{setDecision('RECHAZAR');setRevisando(detalle);setDetalle(null);}}>Rechazar</Button>
          <Button variant="primary" icon={CheckCircle2} disabled={!detalle.archivo_disponible} onClick={()=>{setDecision('APROBAR');setRevisando(detalle);setDetalle(null);}}>Confirmar cobro</Button>
        </>}
      </div>}>
      {detalle&&<div className="space-y-4">
        <div className="flex items-center justify-between gap-2"><p className="text-lg font-semibold text-brand-900">{moneySeparacion(detalle.monto_pago,detalle.moneda)}</p><StatusBadge status={detalle.estado_voucher==='PENDIENTE'?'Por revisar':detalle.estado_voucher==='RECHAZADO'?'Rechazado':'Aprobado'}/></div>
        <dl className="grid gap-3 text-sm sm:grid-cols-2"><div><dt className="text-xs text-brand-500">Cliente</dt><dd>{detalle.nombre_cliente||'—'}</dd></div><div><dt className="text-xs text-brand-500">Venta</dt><dd>{detalle.codigo_venta}</dd></div><div><dt className="text-xs text-brand-500">Proyecto / lote</dt><dd>{detalle.proyecto||'—'} · {detalle.lote||'—'}</dd></div><div><dt className="text-xs text-brand-500">Método / operación</dt><dd>{detalle.metodo_pago} · {detalle.codigo_metodo==='EFECTIVO'?'No aplica':detalle.numero_operacion||'—'}</dd></div></dl>
        {detalle.cuotas?.length?<div className="rounded-lg border border-brand-100">{detalle.cuotas.map(c=><div key={c.idCuota} className="flex justify-between border-b border-brand-100 px-3 py-2 text-xs last:border-b-0"><span>Cuota {c.numero}</span><strong>{moneySeparacion(c.monto,detalle.moneda)}</strong></div>)}</div>:detalle.numero_cuota&&<p className="text-xs">Cuota {detalle.numero_cuota}</p>}
        <div className="space-y-2"><p className="text-sm font-semibold">{detalle.codigo_metodo==='EFECTIVO'?'Declaración interna de efectivo':'Comprobantes privados'}</p>
          {detalle.archivos?.length?detalle.archivos.map(a=><div key={a.idArchivo} className="flex items-center gap-2 rounded-md border border-brand-100 px-3 py-2"><span className="min-w-0 flex-1 break-all text-xs">{a.nombre}</span><IconButton icon={Eye} label="Ver comprobante original" disabled={leyendo!==null} onClick={()=>void abrir(detalle,a.idArchivo)}/></div>):<Button variant="secondary" icon={Eye} disabled={leyendo!==null||!detalle.archivo_disponible} onClick={()=>void abrir(detalle)}>Ver comprobante original</Button>}
        </div>
        {!detalle.archivo_disponible&&<p className="text-xs text-amber-800">Hay evidencia no disponible. No se puede confirmar el cobro.</p>}
      </div>}
    </Modal>
    {can('finance.edit')&&<RevisarVoucherCuotaModal
      item={revisando} decision={decision}
      onClose={()=>setRevisando(null)}
      onRevisado={()=>setRevision(n=>n+1)}
    />}
    {can('finance.create')&&<NuevoVoucherInicialModal
      open={inicialAbierto}
      onClose={()=>setInicialAbierto(false)}
      onRegistrado={()=>setRevision(n=>n+1)}
    />}
    {can('finance.create')&&<NuevoVoucherCuotaModal
      open={nuevoAbierto}
      onClose={()=>setNuevoAbierto(false)}
      onRegistrado={()=>setRevision(n=>n+1)}
    />}
  </section>;
}
