import { useEffect, useState } from 'react';
import { RefreshCwIcon, EyeIcon, FileTextIcon } from 'lucide-react';
import { toast } from 'sonner';
import { PageHeader } from '../components/ui/PageHeader';
import { Card, CardHeader } from '../components/ui/Card';
import { Button } from '../components/ui/Button';
import { Table, TD, TH, TR } from '../components/ui/Table';
import { Pagination } from '../components/ui/Pagination';
import { SearchInput,Select,Input } from '../components/ui/Field';
import { metodosSeparacion } from '../components/finance/FiltrosSeparacion';
import { Alert, EmptyState } from '../components/ui/Feedback';
import { Tabs } from '../components/ui/Tabs';
import { Modal } from '../components/ui/Modal';
import { StatusBadge } from '../components/ui/Badge';
import { Gate } from '../components/auth/PermissionRoute';
import { useAuth } from '../contexts/AuthContext';
import { TrendChart } from '../components/dashboard/TrendChart';
import { anulacionesBackend } from '../services/anulacionesBackend';
import { crmBackend, type CrmHistorialFinanciero, type CrmHistorialCobro } from '../services/crmBackend';
import { SeparacionesFinanzasPanel } from '../components/finance/SeparacionesFinanzasPanel';
import { CuotasFinanzasPanel } from '../components/finance/CuotasFinanzasPanel';
import { VentasFinanzasPanel } from '../components/finance/VentasFinanzasPanel';

const money=(n:number,moneda:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:moneda,minimumFractionDigits:2,maximumFractionDigits:2}).format(n);
const conceptos:Record<string,string>={TODOS:'Todos',SEPARACION:'Separaciones',INICIAL:'Iniciales',CUOTA:'Cuotas',CONTADO:'Contado'};
const nombresConcepto:Record<string,string>={...conceptos,SEPARACION:'Separación',INICIAL:'Inicial',CUOTA:'Cuota',FINANCIAMIENTO:'Financiamiento por clasificar',VENTA:'Venta por clasificar',OTRO:'Cobro por clasificar'};
const TAMANO_PAGINA=15;
const esEfectivo=(metodo:string|null)=>metodo?.trim().toLocaleLowerCase('es-PE')==='efectivo';
const estados:Record<string,string>={TODOS:'Todos los estados',CONFIRMADO:'Confirmado',REGISTRADO:'En revisión',ANULADO:'Anulado',DEVUELTO:'Devuelto',DEVUELTO_PARCIAL:'Devuelto parcialmente',RETENIDO:'Retenido',LIQUIDACION_ASOCIADA:'Liquidación asociada'};
const fecha=(v:string|null)=>v?new Date(v).toLocaleDateString('es-PE',{timeZone:'America/Lima'}):'—';
const estadoVisible=(item:CrmHistorialCobro)=>item.direccion==='EGRESO'&&item.estado==='REGISTRADO'?'Pendiente':estados[item.estado]??item.estado;
const tono=(e:string)=>e==='CONFIRMADO'?'bg-emerald-50 text-emerald-700 border-emerald-200':e==='ANULADO'?'bg-rose-50 text-rose-700 border-rose-200':e==='REGISTRADO'?'bg-amber-50 text-amber-800 border-amber-200':'';

export function Finance() {
  const {can}=useAuth();
  const [tab,setTab]=useState('movimientos');
  const [subtab,setSubtab]=useState('separaciones');
  const [direccion,setDireccion]=useState('TODOS');
  const [buscar,setBuscar]=useState('');
  const [consulta,setConsulta]=useState('');
  const [pagina,setPagina]=useState(1);
  const [revision,setRevision]=useState(0);
  const [datos,setDatos]=useState<CrmHistorialFinanciero|null>(null);
  const [cargando,setCargando]=useState(true);
  const [error,setError]=useState<string|null>(null);
  const [concepto,setConcepto]=useState('TODOS');
  const [estado,setEstado]=useState('TODOS');
  const [desde,setDesde]=useState('');
  const [hasta,setHasta]=useState('');
  const [proyecto,setProyecto]=useState('');
  const [metodo,setMetodo]=useState('TODOS');
  const [cuenta,setCuenta]=useState('');
  const [moneda,setMoneda]=useState('PEN');
  const [detalle,setDetalle]=useState<CrmHistorialCobro|null>(null);
  const [leyendo,setLeyendo]=useState(false);
  const [grafico,setGrafico]=useState(true);
  const [catalogo,setCatalogo]=useState<{proyectos:string[];monedas:string[];cuentas:{id:number;nombre:string}[];egresos:{codigo:string;nombre:string}[]}>({proyectos:[],monedas:['PEN'],cuentas:[],egresos:[]});
  const invalido=Boolean(desde&&hasta&&desde>hasta);
  useEffect(()=>{
    const timer=window.setTimeout(()=>{setPagina(1);setConsulta(buscar.trim().slice(0,120));},350);
    return ()=>window.clearTimeout(timer);
  },[buscar]);
  useEffect(()=>{
    if((tab!=='movimientos'&&tab!=='egresos')||invalido)return;
    let vigente=true;
    setCargando(true);setError(null);
    void crmBackend.listarHistorialFinanciero({busqueda:consulta,concepto,estado,desde:desde||undefined,hasta:hasta||undefined,proyecto,moneda,pagina,tamano:TAMANO_PAGINA,metodo,idCuenta:cuenta||undefined,direccion:tab==='egresos'?'EGRESO':direccion})
      .then(r=>{if(vigente){setCatalogo({proyectos:r.proyectos,monedas:r.monedas,cuentas:r.cuentasFiltro??[],egresos:r.conceptosEgreso??[]});if(pagina>r.paginas){setPagina(Math.max(1,r.paginas));return;}setDatos(r);}})
      .catch(e=>{if(vigente){setDatos(null);setError(e instanceof Error?e.message:'No se pudo cargar Finanzas.');}})
      .finally(()=>{if(vigente)setCargando(false);});
    return ()=>{vigente=false;};
  },[tab,consulta,concepto,estado,desde,hasta,proyecto,moneda,pagina,revision,invalido,metodo,cuenta,direccion]);
  const resumen=!cargando&&!invalido?datos?.resumen:null;
  const limpiar=()=>{setDireccion('TODOS');setMoneda('PEN');setBuscar('');setConsulta('');setConcepto('TODOS');setEstado('TODOS');setDesde('');setHasta('');setProyecto('');setMetodo('TODOS');setCuenta('');setPagina(1);setRevision(n=>n+1);};
  const abrirVoucher=async(item:CrmHistorialCobro)=>{
    if(leyendo||(!item.idVoucher&&!(item.idSolicitud&&item.idEvidencia)))return;
    setLeyendo(true);
    try{
      const descarga=item.direccion==='EGRESO'&&item.idSolicitud&&item.idEvidencia?(await anulacionesBackend.prepararLectura(item.idSolicitud,item.idEvidencia)).urlLectura:item.idVoucher?(item.tipo==='SEPARACION'?await crmBackend.prepararLecturaVoucherSeparacion(item.idVoucher):await crmBackend.prepararLecturaVoucherCuota(item.idVoucher))?.urlDescarga:null;
      if(!descarga)throw new Error('No hay archivo autorizado disponible.');
      const url=new URL(descarga);
      if(url.protocol!=='https:')throw new Error('El enlace no es seguro.');
      window.open(url.href,'_blank','noopener,noreferrer');
    }catch(e){toast.error('No se pudo abrir el comprobante',{description:e instanceof Error?e.message:'Revise el archivo.'});}
    finally{setLeyendo(false);}
  };
  const items=[
    {id:'movimientos',label:'Historial financiero'},
    ...(can('finance.view')?[{id:'ingresos',label:'Ingresos'},{id:'egresos',label:'Egresos'}]:[])
  ];
  return <div>
    <PageHeader title="Finanzas" description="Historial financiero, gestión de ingresos y egresos. Los saldos por cobrar se consultan en Financiamiento y pagos."/>
    <Tabs className="mb-5 mt-4" active={tab} onChange={id=>{setTab(id);setDireccion('TODOS');limpiar();}} items={items}/>
    {(tab==='movimientos'||tab==='egresos')&&<>
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 xl:grid-cols-4">
        {[
          ...(tab==='egresos'?[
          {nombre:'Egresos confirmados',valor:resumen?.egresos,color:'text-rose-700'},
          {nombre:'Egresos pendientes',valor:resumen?.egresosPendientes,color:'text-amber-800'}
          ]:[{nombre:'Ingresos confirmados',valor:resumen?.confirmado,color:'text-emerald-700'},
          {nombre:'Egresos confirmados',valor:resumen?.egresos,color:'text-rose-700'},
          {nombre:'Flujo neto (filtrado)',valor:resumen?.neto,color:'text-brand-900'},
          {nombre:'Cobros por revisar',valor:resumen?.registrado,color:'text-amber-800'},
          {nombre:'Egresos pendientes',valor:resumen?.egresosPendientes,color:'text-amber-800'},
          {nombre:'Pagos anulados',valor:resumen?.anulado,color:'text-brand-500'}])
        ].map(a=><Card key={a.nombre} className="p-3">
          <p className="text-xs text-brand-500">{a.nombre}</p>
          <p className={'mt-1 text-xl font-semibold tabular-nums '+a.color}>{a.valor===undefined?'—':money(a.valor,moneda)}</p>
        </Card>)}
      </div>
      <Card className="my-3">
        <CardHeader title="Ingresos y egresos confirmados por mes" description="Últimos seis meses según fecha de confirmación y filtros actuales."
          actions={<Button size="sm" aria-expanded={grafico} onClick={()=>setGrafico(v=>!v)}>{grafico?'Ocultar gráfico':'Ver gráfico'}</Button>}/>
        {grafico&&!invalido&&!cargando&&datos?.meses?.length?<div className="p-4"><TrendChart data={datos.meses.map(m=>({mes:m.mes,confirmado:m.confirmado,egresos:m.egresos,neto:m.confirmado-m.egresos}))} series={tab==='egresos'?[{key:'egresos',label:'Egresos',type:'bar',color:'#dc5959'}]:[{key:'confirmado',label:'Ingresos',type:'bar',color:'#4cbb17'},{key:'egresos',label:'Egresos',type:'bar',color:'#dc5959'},{key:'neto',label:'Flujo neto',type:'line',color:'#4383b7'}]} height={180} valuePrefix={moneda==='PEN'?'S/ ':moneda+' '}/></div>:null}
      </Card>
      {grafico&&!invalido&&!cargando&&datos?.categorias?.length?<Card className="my-3">
        <CardHeader title="Distribución por concepto" description="Movimientos confirmados según los filtros actuales."/>
        <div className="grid gap-4 p-4 sm:grid-cols-2">{(['INGRESO','EGRESO'] as const).filter(d=>tab!=='egresos'||d==='EGRESO').map(d=>{
          const grupos=datos.categorias!.filter(c=>c.direccion===d);
          const total=grupos.reduce((n,c)=>n+c.monto,0);
          return <div key={d}><p className="mb-2 text-sm font-medium text-brand-900">{d==='INGRESO'?'Ingresos':'Egresos'}</p>
            {grupos.length?grupos.map(c=><div key={c.concepto} className="mb-2"><div className="flex justify-between gap-2 text-xs"><span>{nombresConcepto[c.concepto]??catalogo.egresos.find(x=>x.codigo===c.concepto)?.nombre??c.concepto}</span><span>{money(c.monto,moneda)}</span></div><div className="mt-1 h-2 rounded bg-brand-100"><div className={'h-2 rounded '+(d==='INGRESO'?'bg-emerald-500':'bg-rose-500')} style={{width:(total>0?100*c.monto/total:0)+'%'}}/></div></div>):<p className="text-xs text-brand-500">Sin movimientos confirmados.</p>}
          </div>;
        })}</div>
      </Card>:null}
      <Card>
        <CardHeader title={tab==='egresos'?'Historial de egresos':'Historial de movimientos'} description="Los cobros confirmados se conservan como ingresos; las devoluciones son egresos independientes. Los importes declarados aún no conciliados figuran en revisión."
          />
        <div className="space-y-3 border-b border-brand-100 px-4 py-3">
          <div className="flex flex-wrap items-center gap-2">
            {tab==='movimientos'&&<Select className="w-full sm:w-[220px]" aria-label="Tipo de movimiento" value={direccion} onChange={e=>{setDireccion(e.target.value);setConcepto('TODOS');setMetodo('TODOS');setEstado('TODOS');setPagina(1);}}><option value="TODOS">Todos los movimientos</option><option value="INGRESO">Ingresos</option><option value="EGRESO">Egresos</option></Select>}
            <Select className="w-full sm:w-[120px]" aria-label="Moneda" value={moneda} onChange={e=>{setMoneda(e.target.value);setPagina(1);}}>{catalogo.monedas.map(m=><option key={m} value={m}>{m}</option>)}</Select>
          </div>
          <div className="flex flex-wrap gap-1.5">
            {Object.entries({...((tab==='egresos'||direccion==='EGRESO')?{TODOS:'Todos'}:conceptos),...((tab==='egresos'||direccion!=='INGRESO')?Object.fromEntries(catalogo.egresos.map(c=>[c.codigo,c.nombre])):{})}).map(([key,label])=><button key={key} type="button" aria-pressed={concepto===key}
              onClick={()=>{setConcepto(key);setPagina(1);}}
              className={'rounded-md border px-3 py-1.5 text-xs font-medium '+(concepto===key?'border-brand-800 bg-brand-800 text-white':'border-brand-200 bg-white text-brand-700 hover:bg-brand-50')}>{label}</button>)}
          </div>
          <div className="flex flex-wrap items-center gap-3">
            <SearchInput className="w-full sm:min-w-[180px] sm:flex-1" label="Buscar movimiento" value={buscar} onValueChange={setBuscar} placeholder="Cliente, lote, código o referencia…"/>
            <Select className="w-full sm:w-[180px]" aria-label="Estado" value={estado} onChange={e=>{setEstado(e.target.value);setPagina(1);}}>{Object.entries(estados).map(([key,label])=><option value={key} key={key}>{label}</option>)}</Select>
            <Select className="w-full sm:w-[190px]" aria-label="Proyecto" value={proyecto} onChange={e=>{setProyecto(e.target.value);setPagina(1);}}><option value="">Todos los proyectos</option>{catalogo.proyectos.map(p=><option key={p} value={p}>{p}</option>)}</Select>
            <Select className="w-full sm:w-[185px]" aria-label="Método de pago" disabled={tab==='egresos'||direccion==='EGRESO'} value={metodo} onChange={e=>{setMetodo(e.target.value);setPagina(1);}}>{metodosSeparacion.map(([codigo,nombre])=><option key={codigo} value={codigo}>{nombre}</option>)}</Select>
            <Select className="w-full sm:w-[190px]" aria-label="Cuenta financiera" value={cuenta} onChange={e=>{setCuenta(e.target.value);setPagina(1);}}><option value="">Todas las cuentas</option>{catalogo.cuentas.map(c=><option key={c.id} value={String(c.id)}>{c.nombre}</option>)}</Select>
          </div>
          <div className="flex flex-wrap items-center gap-3">
            <label className="flex min-w-0 flex-1 items-center gap-2 text-xs text-brand-600 sm:flex-none">Desde<Input className="min-w-0 sm:w-[150px]" type="date" value={desde} onChange={e=>{setDesde(e.target.value);setPagina(1);}}/></label>
            <label className="flex min-w-0 flex-1 items-center gap-2 text-xs text-brand-600 sm:flex-none">Hasta<Input className="min-w-0 sm:w-[150px]" type="date" value={hasta} onChange={e=>{setHasta(e.target.value);setPagina(1);}}/></label>
            <button type="button" aria-label="Restablecer filtros y recargar" title="Restablecer filtros y recargar" className="inline-flex h-11 w-11 shrink-0 items-center justify-center rounded-md border border-brand-200 bg-white text-brand-700 hover:bg-brand-50 sm:h-9 sm:w-9" onClick={limpiar}><RefreshCwIcon className="h-4 w-4" aria-hidden="true"/></button>
          </div>
          {invalido&&<p role="alert" className="text-xs text-rose-700">La fecha inicial no puede ser posterior a la final.</p>}
        </div>
        {!invalido&&error&&<div className="p-4"><Alert tone="danger" title="Error al consultar movimientos">{error}</Alert></div>}
        {!invalido&&cargando&&<p className="p-5 text-sm text-brand-500">Consultando movimientos…</p>}
        {!invalido&&!cargando&&!error&&datos?.total===0&&<EmptyState title="Sin movimientos" description="No hay movimientos registrados para los filtros seleccionados."/>}
        {!invalido&&!cargando&&!error&&Boolean(datos?.total)&&
          <Table showOverflowHint={false} columnWidths={[105,215,165,230,135,155,115,125,80]}
            head={<><TH>Fecha</TH><TH>Movimiento / persona</TH><TH>Concepto</TH><TH>Proyecto / lote</TH><TH>Método</TH><TH>Cuenta financiera</TH><TH align="right">Importe</TH><TH>Estado</TH><TH>Detalle</TH></>}>
            {datos?.items.map(item=><TR key={item.claveFila??item.idPago}>
              <TD className="whitespace-nowrap">{fecha(item.fechaOperacion)}{item.origen==='DECLARADO_VENTA'&&<span className="block text-xs text-brand-500">Registro</span>}</TD>
              <TD><span className="block break-all font-semibold text-brand-900">{item.origen==='DECLARADO_VENTA'?'Pendiente de conciliación':item.codigoVisible??item.codigo}</span><span className="block text-xs text-brand-500">{item.cliente??(item.direccion==='EGRESO'?'Beneficiario no vinculado':'Cliente no vinculado')}</span></TD>
              <TD><span className="block">{nombresConcepto[item.concepto]??catalogo.egresos.find(c=>c.codigo===item.concepto)?.nombre??item.concepto}</span>{(item.venta??item.reserva)&&<span className="block text-xs text-brand-500">{item.venta??item.reserva}</span>}</TD>
              <TD><span className="block font-medium text-brand-900">{item.proyecto??'—'}</span><span className="block text-xs text-brand-500">{item.lote??'—'}</span></TD>
              <TD>{item.metodoPago??'—'}</TD><TD>{item.cuentaReceptora??'Sin cuenta registrada'}</TD>
              <TD align="right" className="font-medium tabular-nums whitespace-nowrap"><span className={item.direccion==='EGRESO'?'text-rose-700':'text-emerald-700'}>{item.direccion==='EGRESO'?'− ':item.estado==='CONFIRMADO'?'+ ':''}{money(item.monto,item.moneda)}</span></TD>
              <TD><StatusBadge status={estadoVisible(item)} className={tono(item.estado)}/>{item.situacionLiquidacion&&<span className="mt-1 block text-xs text-amber-800">{estados[item.situacionLiquidacion]??item.situacionLiquidacion}</span>}{item.idSolicitud&&<span className="block text-xs text-brand-500">ANU-{String(item.idSolicitud).padStart(6,'0')}</span>}</TD>
              <TD><Button icon={EyeIcon} variant="ghost" size="sm" onClick={()=>setDetalle(item)}>Ver</Button></TD>
            </TR>)}
          </Table>}
        {!invalido&&!cargando&&!error&&datos&&<Pagination page={datos.pagina} pageSize={TAMANO_PAGINA} total={datos.total} onPageChange={setPagina}/>}

      </Card>
    </>}
    <Modal open={detalle!==null} onClose={()=>setDetalle(null)} title="Detalle del movimiento" description="Consulta de la operación. No modifica ingresos ni egresos." width="max-w-2xl">
      {detalle&&<div className="space-y-4">
        <div className="rounded-lg border border-brand-100 bg-brand-50 p-4"><p className="text-xs text-brand-500">{nombresConcepto[detalle.concepto]??catalogo.egresos.find(c=>c.codigo===detalle.concepto)?.nombre??detalle.concepto} · {estadoVisible(detalle)}</p><p className="text-2xl font-semibold text-brand-900">{money(detalle.monto,detalle.moneda)}</p><p className="break-all text-sm text-brand-600">{detalle.origen==='DECLARADO_VENTA'?'Pendiente de conciliación':detalle.codigoVisible??detalle.codigo}</p></div>
        {detalle.liquidaciones?.map(l=><div key={l.idSolicitud} className="rounded-md border border-brand-100 p-3 text-sm"><p className="font-medium">Liquidación de operación · ANU-{String(l.idSolicitud).padStart(6,'0')}</p><p>Recibido: {money(l.recibido,l.moneda)} · Devuelto: {money(l.devolucion,l.moneda)} · Retenido: {money(l.retencion,l.moneda)}</p><p className="text-xs text-brand-500">Importes del expediente completo, no una imputación individual a este cobro.</p></div>)}
        {detalle.idSolicitud&&<p className="text-sm">Expediente de devolución: ANU-{String(detalle.idSolicitud).padStart(6,'0')}</p>}
        {detalle.origen==='DECLARADO_VENTA'&&<Alert tone="info" title="Importe declarado de venta">Pendiente de revisión o conciliación. No es un pago confirmado. Consulta sus comprobantes en Ventas.</Alert>}
        <dl className="grid grid-cols-1 gap-3 sm:grid-cols-2">
          {[
            [detalle.direccion==='EGRESO'?'Beneficiario':'Cliente',detalle.cliente],['Proyecto',detalle.proyecto],['Lote',detalle.lote],
            ...(detalle.reserva?[['Código de separación',detalle.reserva]]:[]),...(detalle.venta?[['Venta',detalle.venta]]:[]),
            ['Método de pago',detalle.metodoPago],[detalle.direccion==='EGRESO'?'Cuenta de origen':'Cuenta receptora',detalle.cuentaReceptora],
            ['N.º operación',esEfectivo(detalle.metodoPago)?'No aplica':detalle.referencia],
            [detalle.origen==='DECLARADO_VENTA'?'Fecha de registro':'Fecha de operación',fecha(detalle.fechaOperacion)],['Fecha de confirmación',fecha(detalle.fechaConfirmacion)],
            ...(detalle.direccion==='EGRESO'?[]:[[detalle.tipo==='SEPARACION'?'Importe aplicado a venta':'Monto aplicado',money(detalle.montoAplicado,detalle.moneda)],['Estado del voucher',detalle.estadoVoucher],['Código voucher',detalle.comprobanteVisible??detalle.comprobante]]),
            ...(detalle.codigoVisible&&detalle.codigoVisible!==detalle.codigo?[['Código original del pago',detalle.codigo]]:[]),
            ...(detalle.comprobanteVisible&&detalle.comprobanteVisible!==detalle.comprobante?[['Código original del voucher',detalle.comprobante]]:[])
          ].map(([label,value])=><div key={label} className="min-w-0 border-b border-brand-100 pb-2"><dt className="text-xs text-brand-500">{label}</dt><dd className="mt-0.5 break-words text-sm font-medium text-brand-900">{value??'—'}</dd></div>)}
        </dl>
        {((detalle.idVoucher&&['SEPARACION','FINANCIAMIENTO'].includes(detalle.tipo))||(detalle.idSolicitud&&detalle.idEvidencia&&can('annulments.view')))?<Button icon={FileTextIcon} disabled={leyendo} onClick={()=>void abrirVoucher(detalle)}>{leyendo?'Consultando…':'Ver comprobante'}</Button>:<p className="text-xs text-brand-500">No hay comprobante disponible para consulta con los permisos actuales.</p>}
      </div>}
    </Modal>
    {tab==='ingresos'&&<Gate permission="finance.view"><Tabs className="mb-4" items={[{id:'separaciones',label:'Separaciones'},{id:'ventas',label:'Ventas'},{id:'cuotas',label:'Cuotas'}]} active={subtab} onChange={setSubtab}/>{subtab==='separaciones'&&<SeparacionesFinanzasPanel/>}{subtab==='ventas'&&<VentasFinanzasPanel/>}{subtab==='cuotas'&&<CuotasFinanzasPanel/>}</Gate>}

  </div>;
}
