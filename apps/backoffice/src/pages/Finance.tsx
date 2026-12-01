import { useEffect, useState } from 'react';
import { RefreshCwIcon, EyeIcon, FileTextIcon } from 'lucide-react';
import { toast } from 'sonner';
import { PageHeader } from '../components/ui/PageHeader';
import { Card, CardHeader } from '../components/ui/Card';
import { Button } from '../components/ui/Button';
import { Table, TD, TH, TR } from '../components/ui/Table';
import { Pagination } from '../components/ui/Pagination';
import { SearchInput } from '../components/ui/Field';
import { Alert, EmptyState } from '../components/ui/Feedback';
import { Tabs } from '../components/ui/Tabs';
import { Modal } from '../components/ui/Modal';
import { StatusBadge } from '../components/ui/Badge';
import { Gate } from '../components/auth/PermissionRoute';
import { useAuth } from '../contexts/AuthContext';
import { TrendChart } from '../components/dashboard/TrendChart';
import { crmBackend, type CrmHistorialCobros, type CrmHistorialCobro } from '../services/crmBackend';
import { SeparacionVouchersPanel } from '../components/finance/SeparacionVouchersPanel';
import { VouchersCuotasPanel } from '../components/finance/VouchersCuotasPanel';
import { AplicacionesPagosPanel } from '../components/finance/AplicacionesPagosPanel';
import { ConciliacionIntegralPanel } from '../components/finance/ConciliacionIntegralPanel';
import { ConciliacionesSeparacionPanel } from '../components/finance/ConciliacionesSeparacionPanel';
import { CobrosVentasPendientesPanel } from '../components/finance/CobrosVentasPendientesPanel';
import { ReservasVencidasPanel } from '../components/finance/ReservasVencidasPanel';
import { CuentasReceptorasPanel } from '../components/finance/CuentasReceptorasPanel';

const money=(n:number,moneda:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:moneda,minimumFractionDigits:2,maximumFractionDigits:2}).format(n);
const conceptos:Record<string,string>={TODOS:'Todos',SEPARACION:'Separaciones',INICIAL:'Iniciales',CUOTA:'Cuotas',CONTADO:'Contado'};
const nombresConcepto:Record<string,string>={...conceptos,SEPARACION:'Separación',INICIAL:'Inicial',CUOTA:'Cuota',FINANCIAMIENTO:'Financiamiento por clasificar',VENTA:'Venta por clasificar',OTRO:'Cobro por clasificar'};
const TAMANO_PAGINA=15;
const esEfectivo=(metodo:string|null)=>metodo?.trim().toLocaleLowerCase('es-PE')==='efectivo';
const estados:Record<string,string>={TODOS:'Todos los estados',CONFIRMADO:'Confirmado',REGISTRADO:'En revisión',ANULADO:'Anulado'};
const fecha=(v:string|null)=>v?new Date(v).toLocaleDateString('es-PE',{timeZone:'America/Lima'}):'—';
const control='block h-9 w-full rounded-md border border-brand-200 bg-white px-2 text-sm text-brand-800';
const tono=(e:string)=>e==='CONFIRMADO'?'bg-emerald-50 text-emerald-700 border-emerald-200':e==='ANULADO'?'bg-rose-50 text-rose-700 border-rose-200':e==='REGISTRADO'?'bg-amber-50 text-amber-800 border-amber-200':'';

export function Finance() {
  const {can}=useAuth();
  const [tab,setTab]=useState('movimientos');
  const [buscar,setBuscar]=useState('');
  const [consulta,setConsulta]=useState('');
  const [pagina,setPagina]=useState(1);
  const [revision,setRevision]=useState(0);
  const [datos,setDatos]=useState<CrmHistorialCobros|null>(null);
  const [cargando,setCargando]=useState(true);
  const [error,setError]=useState<string|null>(null);
  const [concepto,setConcepto]=useState('TODOS');
  const [estado,setEstado]=useState('TODOS');
  const [desde,setDesde]=useState('');
  const [hasta,setHasta]=useState('');
  const [proyecto,setProyecto]=useState('');
  const [moneda,setMoneda]=useState('PEN');
  const [detalle,setDetalle]=useState<CrmHistorialCobro|null>(null);
  const [leyendo,setLeyendo]=useState(false);
  const [grafico,setGrafico]=useState(true);
  const [catalogo,setCatalogo]=useState<{proyectos:string[];monedas:string[]}>({proyectos:[],monedas:['PEN']});
  const invalido=Boolean(desde&&hasta&&desde>hasta);
  useEffect(()=>{
    const timer=window.setTimeout(()=>{setPagina(1);setConsulta(buscar);},350);
    return ()=>window.clearTimeout(timer);
  },[buscar]);
  useEffect(()=>{
    if(tab!=='movimientos'||invalido)return;
    let vigente=true;
    setCargando(true);setError(null);
    void crmBackend.listarHistorialCobros({busqueda:consulta,concepto,estado,desde:desde||undefined,hasta:hasta||undefined,proyecto,moneda,pagina,tamano:TAMANO_PAGINA})
      .then(r=>{if(vigente){setCatalogo({proyectos:r.proyectos,monedas:r.monedas});if(pagina>r.paginas){setPagina(Math.max(1,r.paginas));return;}setDatos(r);}})
      .catch(e=>{if(vigente){setDatos(null);setError(e instanceof Error?e.message:'No se pudo cargar Finanzas.');}})
      .finally(()=>{if(vigente)setCargando(false);});
    return ()=>{vigente=false;};
  },[tab,consulta,concepto,estado,desde,hasta,proyecto,moneda,pagina,revision,invalido]);
  const resumen=!cargando&&!invalido?datos?.resumen:null;
  const limpiar=()=>{setBuscar('');setConsulta('');setConcepto('TODOS');setEstado('TODOS');setDesde('');setHasta('');setProyecto('');setPagina(1);};
  const abrirVoucher=async(item:CrmHistorialCobro)=>{
    if(!item.idVoucher||leyendo)return;
    setLeyendo(true);
    try{
      const enlace=item.tipo==='SEPARACION'?await crmBackend.prepararLecturaVoucherSeparacion(item.idVoucher):await crmBackend.prepararLecturaVoucherCuota(item.idVoucher);
      if(!enlace?.urlDescarga)throw new Error('No hay archivo autorizado disponible.');
      const url=new URL(enlace.urlDescarga);
      if(url.protocol!=='https:')throw new Error('El enlace no es seguro.');
      window.open(url.href,'_blank','noopener,noreferrer');
    }catch(e){toast.error('No se pudo abrir el comprobante',{description:e instanceof Error?e.message:'Revise el archivo.'});}
    finally{setLeyendo(false);}
  };
  const items=[
    {id:'movimientos',label:'Historial de cobros',count:datos?.total??null},
    ...(can('finance.view')?[
      {id:'cobros_ventas',label:'Revisión y cobros de ventas'},
      {id:'reservas_vencidas',label:'Separaciones vencidas'},
      {id:'cuentas_receptoras',label:'Cuentas receptoras'},
      {id:'vouchers_cuotas',label:'Vouchers de cuotas e inicial'},
      {id:'vouchers_separaciones',label:'Vouchers de separaciones'},
      {id:'imputaciones',label:'Aplicación de pagos'},
      {id:'conciliacion_integral',label:'Conciliación integral'},
      {id:'conciliaciones_separaciones',label:'Conciliación de separaciones'}
    ]:[])
  ];
  return <div>
    <PageHeader title="Finanzas" description="Cobros, revisión financiera, aplicación de pagos y conciliación. Los saldos por cobrar se consultan en Financiamiento y pagos."/>
    <Tabs className="mb-5 mt-4" active={tab} onChange={setTab} items={items}/>
    {tab==='movimientos'&&<>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 xl:grid-cols-4">
        {[
          {nombre:'Pagos confirmados',valor:resumen?.confirmado,color:'text-emerald-700'},
          {nombre:'Pagos en revisión',valor:resumen?.registrado,color:'text-amber-800'},
          {nombre:'Pagos aplicados',valor:resumen?.aplicado,color:'text-brand-900'},
          {nombre:'Financiamiento sin aplicar',valor:resumen?.confirmadoSinImputarFinanciamiento,color:'text-brand-900'}
        ].map(a=><Card key={a.nombre} className="p-3">
          <p className="text-xs text-brand-500">{a.nombre}</p>
          <p className={'mt-1 text-xl font-semibold tabular-nums '+a.color}>{a.valor===undefined?'—':money(a.valor,moneda)}</p>
        </Card>)}
      </div>
      <Card className="my-3">
        <CardHeader title="Pagos confirmados por mes" description="Últimos seis meses según fecha de confirmación y filtros actuales."
          actions={<Button size="sm" aria-expanded={grafico} onClick={()=>setGrafico(v=>!v)}>{grafico?'Ocultar gráfico':'Ver gráfico'}</Button>}/>
        {grafico&&!invalido&&!cargando&&datos?.meses?.length?<div className="p-4"><TrendChart data={datos.meses} series={[{key:'confirmado',label:'Pagos confirmados',type:'bar',color:'#4cbb17'}]} height={180} valuePrefix={moneda==='PEN'?'S/ ':moneda+' '}/></div>:null}
      </Card>
      <Card>
        <CardHeader title="Historial de cobros" description="Separaciones, iniciales, cuotas y contado. Los importes declarados de ventas aún no conciliados figuran en revisión."
          actions={<Button icon={RefreshCwIcon} size="sm" onClick={()=>setRevision(v=>v+1)} disabled={cargando||invalido}>Actualizar</Button>}/>
        <div className="space-y-3 border-b border-brand-100 px-4 py-3">
          <div className="flex flex-wrap gap-1.5">
            {Object.entries(conceptos).map(([key,label])=><button key={key} type="button" aria-pressed={concepto===key}
              onClick={()=>{setConcepto(key);setPagina(1);}}
              className={'rounded-md border px-3 py-1.5 text-xs font-medium '+(concepto===key?'border-brand-800 bg-brand-800 text-white':'border-brand-200 bg-white text-brand-700 hover:bg-brand-50')}>{label}</button>)}
          </div>
          <div className="grid grid-cols-1 gap-2 sm:grid-cols-2 xl:grid-cols-6">
            <div className="xl:col-span-2"><p className="text-xs text-brand-500">Buscar</p>
              <SearchInput label="Buscar movimiento" value={buscar} onValueChange={setBuscar} placeholder="Cliente, lote, código o referencia…"/></div>
            <label className="text-xs text-brand-500">Estado<select className={control} value={estado} onChange={e=>{setEstado(e.target.value);setPagina(1);}}>
              {Object.entries(estados).map(([key,label])=><option value={key} key={key}>{label}</option>)}</select></label>
            <label className="text-xs text-brand-500">Proyecto<select className={control} value={proyecto} onChange={e=>{setProyecto(e.target.value);setPagina(1);}}>
              <option value="">Todos los proyectos</option>{catalogo.proyectos.map(p=><option key={p} value={p}>{p}</option>)}</select></label>
            <label className="text-xs text-brand-500">Desde<input className={control} type="date" value={desde} onChange={e=>{setDesde(e.target.value);setPagina(1);}}/></label>
            <label className="text-xs text-brand-500">Hasta<input className={control} type="date" value={hasta} onChange={e=>{setHasta(e.target.value);setPagina(1);}}/></label>
          </div>
          <div className="flex flex-wrap items-center justify-between gap-2">
            <label className="flex items-center gap-2 text-xs text-brand-500">Moneda<select className="rounded-md border border-brand-200 bg-white px-2 py-1 text-sm" value={moneda} onChange={e=>{setMoneda(e.target.value);setPagina(1);}}>
              {catalogo.monedas.map(m=><option key={m} value={m}>{m}</option>)}</select></label>
            <Button variant="ghost" size="sm" onClick={limpiar}>Limpiar filtros</Button>
          </div>
          {invalido&&<p role="alert" className="text-xs text-rose-700">La fecha inicial no puede ser posterior a la final.</p>}
        </div>
        {!invalido&&error&&<div className="p-4"><Alert tone="danger" title="Error al consultar cobros">{error}</Alert></div>}
        {!invalido&&cargando&&<p className="p-5 text-sm text-brand-500">Consultando cobros…</p>}
        {!invalido&&!cargando&&!error&&datos?.total===0&&<EmptyState title="Sin cobros" description="No hay pagos registrados para los filtros seleccionados."/>}
        {!invalido&&!cargando&&!error&&Boolean(datos?.total)&&
          <Table columnWidths={[125,310,205,350,180,140,160,100]}
            head={<><TH>Fecha</TH><TH>Pago / cliente</TH><TH>Concepto</TH><TH>Proyecto / lote</TH><TH>Método</TH><TH align="right">Importe</TH><TH>Estado</TH><TH>Detalle</TH></>}>
            {datos?.items.map(item=><TR key={item.claveFila??item.idPago}>
              <TD className="whitespace-nowrap">{fecha(item.fechaOperacion)}{item.origen==='DECLARADO_VENTA'&&<span className="block text-xs text-brand-500">Registro</span>}</TD>
              <TD><span className="block break-all font-semibold text-brand-900">{item.origen==='DECLARADO_VENTA'?'Pendiente de conciliación':item.codigoVisible??item.codigo}</span><span className="block text-xs text-brand-500">{item.cliente??'Cliente no vinculado'}</span></TD>
              <TD><span className="block">{nombresConcepto[item.concepto]??item.concepto}</span>{(item.tipo==='SEPARACION'?item.reserva:item.venta)&&<span className="block text-xs text-brand-500">{item.tipo==='SEPARACION'?item.reserva:item.venta}</span>}</TD>
              <TD><span className="block font-medium text-brand-900">{item.proyecto??'—'}</span><span className="block text-xs text-brand-500">{item.lote??'—'}</span></TD>
              <TD>{item.metodoPago??'—'}</TD>
              <TD align="right" className="font-medium tabular-nums whitespace-nowrap">{money(item.monto,item.moneda)}</TD>
              <TD><StatusBadge status={estados[item.estado]??item.estado} className={tono(item.estado)}/></TD>
              <TD><Button icon={EyeIcon} variant="ghost" size="sm" onClick={()=>setDetalle(item)}>Ver</Button></TD>
            </TR>)}
          </Table>}
        {!invalido&&!cargando&&!error&&datos&&<Pagination page={datos.pagina} pageSize={TAMANO_PAGINA} total={datos.total} onPageChange={setPagina}/>}

      </Card>

    </>}
    <Modal open={detalle!==null} onClose={()=>setDetalle(null)} title="Detalle del cobro" description="Consulta de la operación. No modifica ni aplica pagos." width="max-w-2xl">
      {detalle&&<div className="space-y-4">
        <div className="rounded-lg border border-brand-100 bg-brand-50 p-4"><p className="text-xs text-brand-500">{nombresConcepto[detalle.concepto]??detalle.concepto} · {estados[detalle.estado]??detalle.estado}</p><p className="text-2xl font-semibold text-brand-900">{money(detalle.monto,detalle.moneda)}</p><p className="break-all text-sm text-brand-600">{detalle.origen==='DECLARADO_VENTA'?'Pendiente de conciliación':detalle.codigoVisible??detalle.codigo}</p></div>
        {detalle.origen==='DECLARADO_VENTA'&&<Alert tone="info" title="Importe declarado de venta">Pendiente de revisión o conciliación. No es un pago confirmado. Consulta sus comprobantes en Revisión y cobros de ventas.</Alert>}
        <dl className="grid grid-cols-1 gap-3 sm:grid-cols-2">
          {[
            ['Cliente',detalle.cliente],['Proyecto',detalle.proyecto],['Lote',detalle.lote],
            ...(detalle.tipo==='SEPARACION'?[['Código de reserva',detalle.reserva]]:[['Venta',detalle.venta]]),
            ['Método de pago',detalle.metodoPago],['Cuenta receptora',detalle.cuentaReceptora],
            ['N.º operación',esEfectivo(detalle.metodoPago)?'No aplica':detalle.referencia],
            [detalle.origen==='DECLARADO_VENTA'?'Fecha de registro':'Fecha de operación',fecha(detalle.fechaOperacion)],['Fecha de confirmación',fecha(detalle.fechaConfirmacion)],
            [detalle.tipo==='SEPARACION'?'Importe aplicado a venta':'Monto aplicado',money(detalle.montoAplicado,detalle.moneda)],['Estado del voucher',detalle.estadoVoucher],['Código voucher',detalle.comprobanteVisible??detalle.comprobante],
            ...(detalle.codigoVisible&&detalle.codigoVisible!==detalle.codigo?[['Código original del pago',detalle.codigo]]:[]),
            ...(detalle.comprobanteVisible&&detalle.comprobanteVisible!==detalle.comprobante?[['Código original del voucher',detalle.comprobante]]:[])
          ].map(([label,value])=><div key={label} className="min-w-0 border-b border-brand-100 pb-2"><dt className="text-xs text-brand-500">{label}</dt><dd className="mt-0.5 break-words text-sm font-medium text-brand-900">{value??'—'}</dd></div>)}
        </dl>
        {detalle.idVoucher&&['SEPARACION','FINANCIAMIENTO'].includes(detalle.tipo)?<Button icon={FileTextIcon} disabled={leyendo} onClick={()=>void abrirVoucher(detalle)}>{leyendo?'Consultando…':'Ver comprobante'}</Button>:<p className="text-xs text-brand-500">No hay comprobante disponible mediante la consulta de vouchers de esta operación.</p>}
      </div>}
    </Modal>
    {tab==='cobros_ventas'&&<Gate permission="finance.view"><CobrosVentasPendientesPanel /></Gate>}
    {tab==='reservas_vencidas'&&<Gate permission="finance.view"><ReservasVencidasPanel /></Gate>}
    {tab==='cuentas_receptoras'&&<Gate permission="finance.view"><CuentasReceptorasPanel /></Gate>}
    {tab==='vouchers_cuotas'&&<Gate permission="finance.view"><VouchersCuotasPanel /></Gate>}
    {tab==='vouchers_separaciones'&&<Gate permission="finance.view"><SeparacionVouchersPanel /></Gate>}
    {tab==='imputaciones'&&<Gate permission="finance.view"><AplicacionesPagosPanel /></Gate>}
    {tab==='conciliacion_integral'&&<Gate permission="finance.view"><ConciliacionIntegralPanel /></Gate>}
    {tab==='conciliaciones_separaciones'&&<Gate permission="finance.view"><ConciliacionesSeparacionPanel /></Gate>}
  </div>;
}
