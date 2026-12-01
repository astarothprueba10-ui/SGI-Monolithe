import {useEffect,useState} from 'react';
import {CheckCircle2,Eye,FileWarning,Plus,RefreshCw,Search,XCircle} from 'lucide-react';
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

  const abrir=async(item:CrmVoucherCuotaItem)=>{
    if(!item.archivo_disponible||leyendo!==null)return;
    setLeyendo(item.id_voucher);
    try{
      const r=await crmBackend.prepararLecturaVoucherCuota(item.id_voucher);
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
          {destino==='INICIAL'?'Iniciales adicionales':destino==='HISTORICO'?'Comprobantes históricos':destino==='CUOTA'?'Cobros de cuotas':'Comprobantes de financiamiento'}
        </h2>
        <p className="mt-1 text-xs text-brand-600">
          Verifica el comprobante y el ingreso. El sistema aplica el importe al destino registrado.
        </p>
      </div>
      <div className="flex flex-wrap gap-2">
        <button type="button" onClick={()=>setRevision(n=>n+1)}
          disabled={cargando}
          className="inline-flex items-center gap-1.5 rounded-lg border border-brand-200 px-3 py-2 text-xs font-semibold text-brand-700 hover:bg-brand-50 disabled:opacity-50">
          <RefreshCw className="h-4 w-4"/>Actualizar
        </button>
        {destino!=='CUOTA'&&destino!=='HISTORICO'&&can('finance.create')&&<button type="button"
          onClick={()=>setInicialAbierto(true)}
          className="inline-flex items-center gap-1.5 rounded-lg border border-brand-200 px-3 py-2 text-xs font-semibold text-brand-800">
          <Plus className="h-4 w-4"/>Nuevo comprobante de inicial
        </button>}
        {destino!=='INICIAL'&&destino!=='HISTORICO'&&can('finance.create')&&<button type="button"
          onClick={()=>setNuevoAbierto(true)}
          className="inline-flex items-center gap-1.5 rounded-lg bg-brand-900 px-3 py-2 text-xs font-semibold text-white">
          <Plus className="h-4 w-4"/>Nuevo comprobante de cuota
        </button>}
      </div>
    </div>
    <div className="mt-4 flex flex-wrap items-end gap-3">
      <label className="block min-w-[155px] text-xs text-brand-700">
        Estado del voucher
        <select value={estado} onChange={e=>{
          setEstado(e.target.value as Estado);setPagina(1);
        }} className="mt-1 block w-full rounded-lg border border-brand-200 bg-white px-3 py-2">
          {estados.map(s=><option key={s} value={s}>
            {s==='TODOS'?'Todos':s.charAt(0)+s.slice(1).toLowerCase()}
          </option>)}
        </select>
      </label>
      <form className="flex min-w-[220px] flex-1 gap-2" onSubmit={e=>{
        e.preventDefault();setPagina(1);setTextoAplicado(busqueda.trim());
      }}>
        <label className="flex-1 text-xs text-brand-700">
          Buscar voucher, venta, pago o cliente
          <input type="search" value={busqueda} maxLength={120}
            onChange={e=>setBusqueda(e.target.value)}
            placeholder="Código o comprador"
            className="mt-1 block w-full rounded-lg border border-brand-200 px-3 py-2"
          />
        </label>
        <button type="submit" title="Buscar" aria-label="Buscar comprobantes"
          className="mt-5 inline-flex items-center rounded-lg bg-brand-900 px-3 py-2 text-white">
          <Search className="h-4 w-4"/>
        </button>
      </form>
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
        <Table columnWidths={[125,290,220,250,150,135,170,280]} head={<><TH>Fecha</TH><TH>Pago / cliente</TH><TH>Concepto / venta</TH><TH>Proyecto / lote</TH><TH>Método</TH><TH align="right">Importe</TH><TH>Estado</TH><TH>Acciones</TH></>}>
          {items.map(v=><TR key={v.id_voucher}>
            <TD>{fecha(v.fecha_carga)}</TD>
            <TD><p className="break-all font-semibold">{v.codigo_pago}</p><p className="text-xs text-brand-500">{v.nombre_cliente||'Sin titular identificado'}</p></TD>
            <TD><p>{v.tipo_destino==='INICIAL'?'Inicial adicional':v.tipo_destino==='CUOTA'?`Cuota ${v.numero_cuota??''}`:'Histórico'}</p><p className="text-xs text-brand-500">{v.codigo_venta}</p></TD>
            <TD><p>{v.proyecto??'—'}</p><p className="text-xs text-brand-500">{v.lote??'—'}</p></TD>
            <TD>{v.metodo_pago}</TD>
            <TD align="right" className="whitespace-nowrap font-semibold">{moneySeparacion(v.monto_pago,v.moneda)}</TD>
            <TD><span className={v.estado_voucher==='RECHAZADO'?'text-rose-700':v.estado_pago==='CONFIRMADO'&&v.conciliado&&Number(v.monto_aplicado)>=v.monto_pago?'text-emerald-700':'text-amber-800'}>
              {v.estado_voucher==='RECHAZADO'?'Rechazado':v.estado_voucher==='PENDIENTE'?'Por revisar':v.estado_pago==='CONFIRMADO'&&v.conciliado&&Number(v.monto_aplicado)>=v.monto_pago?'Procesado':'Requiere revisión'}
            </span>{!v.archivo_disponible&&<p className="text-xs text-amber-800"><FileWarning className="inline h-3 w-3"/> Sin archivo verificable</p>}</TD>
            <TD><div className="flex flex-wrap gap-2">
                  <button type="button" onClick={()=>void abrir(v)}
                    disabled={!v.archivo_disponible||leyendo!==null}
                    className="inline-flex items-center gap-1 rounded-lg border border-brand-200 px-3 py-1.5 font-semibold text-brand-700 disabled:cursor-not-allowed disabled:opacity-40">
                    <Eye className="h-3.5 w-3.5"/>Ver archivo
                  </button>
                  {can('finance.edit')&&v.estado_voucher==='PENDIENTE'
                      &&v.estado_pago==='REGISTRADO'&&v.tipo_destino!=='HISTORICO'&&<>
                    <button type="button"
                      onClick={()=>{setDecision('APROBAR');setRevisando(v);}}
                      disabled={!v.archivo_disponible}
                      title="Confirma ingreso y aplica al destino original"
                      className="inline-flex items-center gap-1 rounded-lg border border-green-200 px-2 py-1.5 font-semibold text-green-800 disabled:opacity-40">
                      <CheckCircle2 className="h-3.5 w-3.5"/>Confirmar
                    </button>
                    <button type="button"
                      onClick={()=>{setDecision('RECHAZAR');setRevisando(v);}}
                      className="inline-flex items-center gap-1 rounded-lg border border-rose-200 px-2 py-1.5 font-semibold text-rose-800">
                      <XCircle className="h-3.5 w-3.5"/>Rechazar
                    </button>
                  </>}
                </div>
              </TD>
            </TR>)}
        </Table>
      </div>}
    {!error&&!cargando&&<Pagination page={pagina} pageSize={PAGE_SIZE} total={total} onPageChange={setPagina}/>}
    <p className="mt-3 text-xs text-brand-500">El revisor debe ser distinto del registrador. Los cobros previos sin aplicación se atienden desde Incidencias.</p>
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
