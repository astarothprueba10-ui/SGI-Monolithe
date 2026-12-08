import { nombreVisibleComprobante } from '../../utils/constanciaEfectivo';
import {useEffect,useRef,useState} from 'react';
import {useLocation} from 'react-router-dom';
import {CheckCircle2,Eye,FileWarning,Plus,XCircle} from 'lucide-react';
import {Button,IconButton} from '../ui/Button';
import {Modal} from '../ui/Modal';
import {Select} from '../ui/Field';
import {FiltrosSeparacion,useFiltrosSeparacion} from './FiltrosSeparacion';
import {StatusBadge} from '../ui/Badge';
import {toast} from 'sonner';
import {crmBackend,type CrmVoucherCuotaItem} from '../../services/crmBackend';
import {moneySeparacion} from './separacionesFinanceFormat';
import {Pagination} from '../ui/Pagination';
import {Table,TD,TH,TR} from '../ui/Table';
import {useAuth} from '../../contexts/AuthContext';
import {NuevoVoucherCuotaModal} from './NuevoVoucherCuotaModal';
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
export function VouchersCuotasPanel({destino='CUOTA',onCambio}:{destino?:'CUOTA'|'HISTORICO';onCambio?:()=>void}={}) {
  const {can}=useAuth();
  const filtros=useFiltrosSeparacion();
  const [nuevoAbierto,setNuevoAbierto]=useState(false);
  const [detalle,setDetalle]=useState<CrmVoucherCuotaItem|null>(null);
  const [revisando,setRevisando]=useState<CrmVoucherCuotaItem|null>(null);
  const [decision,setDecision]=useState<'APROBAR'|'RECHAZAR'|'OBSERVAR'>('APROBAR');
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
  const location=useLocation(),avisoAbierto=useRef('');
  useEffect(()=>{const p=new URLSearchParams(location.search);const codigo=p.get('codigo');if(p.get('subtab')==='cuotas'&&codigo&&/^VOU-[A-Z0-9-]+$/.test(codigo)){setBusqueda(codigo);setTextoAplicado(codigo);setPagina(1);setEstado('TODOS');setDetalle(null);}},[location.key,location.search]);
  useEffect(()=>{const id=Number(new URLSearchParams(location.search).get('voucher'));if(!id||avisoAbierto.current===location.key||cargando)return;const v=items.find(x=>x.id_voucher===id);if(v){avisoAbierto.current=location.key;setDetalle(v);}},[location.key,location.search,items,cargando]);

  useEffect(()=>{
    if(filtros.invalido){setItems([]);setTotal(0);setCargando(false);setError(null);return;}
    let activo=true;setCargando(true);setError(null);
    void crmBackend.listarVouchersCuotas({
      estado,busqueda:textoAplicado,pagina,tamano:PAGE_SIZE,destino,idProyecto:filtros.proyecto||undefined,metodo:filtros.metodo,desde:filtros.desde||undefined,hasta:filtros.hasta||undefined,idCuenta:filtros.cuenta||undefined
    }).then(r=>{
      if(activo){filtros.setProyectos(r.proyectos??[]);filtros.setCuentas(r.cuentasFiltro??[]);setItems(r.items);setTotal(r.total);if(pagina>r.paginas)setPagina(Math.max(1,r.paginas));}
    }).catch((err:unknown)=>{
      if(activo){setItems([]);setError(err instanceof Error?err.message:
        'No fue posible consultar los comprobantes de cuotas.');}
    }).finally(()=>{if(activo)setCargando(false);});
    return ()=>{activo=false;};
  },[estado,textoAplicado,pagina,revision,destino,filtros.proyecto,filtros.metodo,filtros.desde,filtros.hasta,filtros.cuenta,filtros.invalido]);

  useEffect(()=>{const t=window.setTimeout(()=>{setPagina(1);setTextoAplicado(busqueda.trim().slice(0,120));},350);return()=>window.clearTimeout(t);},[busqueda]);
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
          Cobros de cuotas
        </h2>
        <p className="mt-1 text-xs text-brand-600">
          Los cobros pendientes se priorizan por vencimiento. Revisa primero las cuotas anteriores de cada compra.
        </p>
      </div>
      <div className="flex flex-wrap gap-2">
        {destino==='CUOTA'&&can('finance.create')&&<button type="button"
          onClick={()=>setNuevoAbierto(true)}
          className="inline-flex items-center gap-1.5 rounded-lg bg-brand-900 px-3 py-2 text-xs font-semibold text-white">
          <Plus className="h-4 w-4"/>Registrar cobro de cuotas
        </button>}
      </div>
    </div>
    <div className="mt-4">
      <FiltrosSeparacion f={filtros} mostrarCuenta fechaLabel="Carga" search={busqueda} onSearchChange={setBusqueda} searchLabel="Buscar comprobantes" placeholder="Comprobante, venta, pago o cliente..." onChange={()=>setPagina(1)}
       onReset={()=>{setEstado('TODOS');setBusqueda('');setTextoAplicado('');setPagina(1);setRevision(n=>n+1);}}
       estado={<Select className="w-full sm:w-[160px]" aria-label="Estado del comprobante" value={estado} onChange={e=>{setEstado(e.target.value as Estado);setPagina(1);}}>{estados.map(s=><option key={s} value={s}>{s==='TODOS'?'Todos los estados':s==='PENDIENTE'?'Por revisar':s==='APROBADO'?'Aprobados':'Rechazados'}</option>)}</Select>}/>
    </div>

    {cargando&&<p className="mt-4 text-xs text-brand-600">Consultando comprobantes…</p>}
    {error&&<p role="alert"
      className="mt-4 rounded-lg border border-rose-200 bg-rose-50 p-3 text-xs text-rose-800">
      {error}</p>}
    {!filtros.invalido&&!cargando&&!error&&items.length===0&&
      <p className="mt-4 rounded-lg border border-brand-100 p-4 text-xs text-brand-600">
        No existen comprobantes que coincidan con los filtros.
      </p>}
    {!cargando&&!error&&items.length>0&&
      <div className="mt-4 rounded-lg border border-brand-100">
        <Table showOverflowHint={false} columnWidths={[100,200,165,210,130,150,110,125,88]} head={<><TH>Fecha</TH><TH>Pago / cliente</TH><TH>Concepto / venta</TH><TH>Proyecto / lote</TH><TH>Método</TH><TH>Cuenta receptora</TH><TH align="right">Importe</TH><TH>Estado</TH><TH align="center">Acción</TH></>}>
          {items.map(v=><TR key={v.id_voucher}>
            <TD>{fecha(v.fecha_carga)}</TD>
            <TD><p className="break-all font-semibold">{v.codigo_pago}</p><p className="text-xs text-brand-500">{v.nombre_cliente||'Sin titular identificado'}</p></TD>
            <TD><p>{v.tipo_destino==='INICIAL'?'Inicial adicional':v.tipo_destino==='CUOTA'?(v.cuotas&&v.cuotas.length>1?'Cuotas '+v.cuotas.map(c=>c.numero).join(', '):`Cuota ${v.numero_cuota??''}`):'Histórico'}</p><p className="text-xs text-brand-500">{v.codigo_venta}</p></TD>
            <TD><p>{v.proyecto??'—'}</p><p className="text-xs text-brand-500">{v.lote??'—'}</p></TD>
            <TD>{v.metodo_pago}</TD><TD>{v.cuenta_receptora??'Sin cuenta registrada'}</TD>
            <TD align="right" className="whitespace-nowrap font-semibold">{moneySeparacion(v.monto_pago,v.moneda)}</TD>
            <TD><span className={v.estado_voucher==='RECHAZADO'?'text-rose-700':v.estado_pago==='CONFIRMADO'&&v.conciliado&&Number(v.monto_aplicado)>=v.monto_pago?'text-emerald-700':'text-amber-800'}>
              {v.observacion_pendiente?'Observado':v.subsanado&&v.estado_voucher==='PENDIENTE'?'Subsanado':v.estado_voucher==='RECHAZADO'?'Rechazado':v.estado_voucher==='PENDIENTE'?'Por revisar':v.estado_pago==='CONFIRMADO'&&v.conciliado&&Number(v.monto_aplicado)>=v.monto_pago?'Procesado':'Requiere revisión'}
            </span>{v.cuota_previa_revision!=null&&<p className="mt-1 text-xs text-amber-800">Revisar primero cuota {v.cuota_previa_revision}</p>}{!v.archivo_disponible&&<p className="text-xs text-amber-800"><FileWarning className="inline h-3 w-3"/> Sin archivo verificable</p>}</TD>
            <TD align="center"><IconButton icon={Eye} label="Ver detalle del cobro" className="border-brand-200 bg-white text-brand-700" onClick={()=>setDetalle(v)}/></TD>
            </TR>)}
        </Table>
      </div>}
    {!error&&!cargando&&<Pagination page={pagina} pageSize={PAGE_SIZE} total={total} onPageChange={setPagina}/>}
    <Modal open={detalle!==null} onClose={()=>setDetalle(null)} width="max-w-3xl" title="Detalle del cobro" description={detalle?.codigo_pago}
      footer={<div className="flex w-full flex-wrap items-center justify-end gap-2">
        {detalle&&can('finance.edit')&&detalle.estado_voucher==='PENDIENTE'&&detalle.estado_pago==='REGISTRADO'&&detalle.tipo_destino!=='HISTORICO'&&<>
          <Button variant="danger" icon={XCircle} onClick={()=>{setDecision('RECHAZAR');setRevisando(detalle);setDetalle(null);}}>Rechazar</Button>
          {detalle.subsanable_portal&&!detalle.observacion_pendiente&&<Button variant="secondary" onClick={()=>{setDecision('OBSERVAR');setRevisando(detalle);setDetalle(null);}}>Solicitar subsanación</Button>}
          <Button variant="primary" icon={CheckCircle2} disabled={detalle.observacion_pendiente||!detalle.archivo_disponible||detalle.cuota_previa_revision!=null} onClick={()=>{setDecision('APROBAR');setRevisando(detalle);setDetalle(null);}}>Confirmar cobro</Button>
        </>}
        <div className="flex w-full justify-end border-t border-brand-100 pt-3"><Button variant="secondary" onClick={()=>setDetalle(null)}>Cerrar</Button></div>
      </div>}>
      {detalle&&<div className="space-y-4">{detalle.cuota_previa_revision!=null&&<p role="status" className="rounded-lg bg-amber-50 p-3 text-sm text-amber-900">Antes de confirmar este cobro, resuelve la cuota {detalle.cuota_previa_revision} que está pendiente de revisión. Puedes rechazar un comprobante inválido sin esperar.</p>}
        {detalle.observacion_pendiente&&<p className="rounded-lg bg-amber-50 p-3 text-xs text-amber-800">{detalle.motivo_observacion}</p>}
        <div className="flex items-center justify-between gap-2"><p className="text-lg font-semibold text-brand-900">{moneySeparacion(detalle.monto_pago,detalle.moneda)}</p><StatusBadge status={detalle.observacion_pendiente?'Observado':detalle.estado_voucher==='PENDIENTE'?(detalle.subsanado?'Subsanado':'Por revisar'):detalle.estado_voucher==='RECHAZADO'?'Rechazado':'Aprobado'}/></div>
        <dl className="grid gap-3 text-sm sm:grid-cols-2"><div><dt className="text-xs text-brand-500">Cliente</dt><dd>{detalle.nombre_cliente||'—'}</dd></div><div><dt className="text-xs text-brand-500">Venta</dt><dd>{detalle.codigo_venta}</dd></div><div><dt className="text-xs text-brand-500">Proyecto / lote</dt><dd>{detalle.proyecto||'—'} · {detalle.lote||'—'}</dd></div><div><dt className="text-xs text-brand-500">Método / operación</dt><dd>{detalle.metodo_pago} · {detalle.codigo_metodo==='EFECTIVO'?'No aplica':detalle.numero_operacion||'—'}</dd></div><div><dt className="text-xs text-brand-500">Cuenta receptora</dt><dd>{detalle.cuenta_receptora??'Sin cuenta registrada'}</dd></div></dl>
        {detalle.cuotas?.length?<div className="rounded-lg border border-brand-100">{detalle.cuotas.map(c=><div key={c.idCuota} className="flex justify-between border-b border-brand-100 px-3 py-2 text-xs last:border-b-0"><span>Cuota {c.numero}</span><strong>{moneySeparacion(c.monto,detalle.moneda)}</strong></div>)}</div>:detalle.numero_cuota&&<p className="text-xs">Cuota {detalle.numero_cuota}</p>}
        <div className="space-y-2"><p className="text-sm font-semibold">{detalle.codigo_metodo==='EFECTIVO'?'Declaración interna de efectivo':'Comprobantes privados'}</p>
          {detalle.archivos?.length?detalle.archivos.map(a=><div key={a.idArchivo} className="flex items-center gap-2 rounded-md border border-brand-100 px-3 py-2"><span className="min-w-0 flex-1 break-all text-xs">{nombreVisibleComprobante(a.nombre,detalle.cuotas?.length===1?'Cuota '+detalle.cuotas[0].numero:detalle.cuotas&&detalle.cuotas.length>1?'Cuotas':detalle.numero_cuota?'Cuota '+detalle.numero_cuota:undefined)}</span><IconButton icon={Eye} label="Ver comprobante original" disabled={leyendo!==null} onClick={()=>void abrir(detalle,a.idArchivo)}/></div>):<Button variant="secondary" icon={Eye} disabled={leyendo!==null||!detalle.archivo_disponible} onClick={()=>void abrir(detalle)}>Ver comprobante original</Button>}
        </div>
        {!detalle.archivo_disponible&&<p className="text-xs text-amber-800">Hay evidencia no disponible. No se puede confirmar el cobro.</p>}
      </div>}
    </Modal>
    {can('finance.edit')&&<RevisarVoucherCuotaModal
      item={revisando} decision={decision}
      onVolver={()=>{setDetalle(revisando);setRevisando(null);}}
      onObservar={()=>setDecision('OBSERVAR')}
      onClose={()=>setRevisando(null)}
      onRevisado={()=>{setRevision(n=>n+1);onCambio?.();}}
    />}
    {destino==='CUOTA'&&can('finance.create')&&<NuevoVoucherCuotaModal
      open={nuevoAbierto}
      onClose={()=>setNuevoAbierto(false)}
      onRegistrado={()=>{setRevision(n=>n+1);onCambio?.();}}
    />}
  </section>;
}
