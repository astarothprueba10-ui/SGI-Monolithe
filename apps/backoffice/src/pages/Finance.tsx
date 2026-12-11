import { useCallback, useEffect, useMemo, useState } from 'react';
import {useLocation} from 'react-router-dom';
import { RefreshCwIcon, EyeIcon, FileTextIcon, ArrowDownLeft, ArrowUpRight, Wallet, Clock, XCircle, Receipt, House, CalendarDays, CheckCircle, ChevronRight, Download } from 'lucide-react';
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
import { CrmPeriodoGlobal, type PeriodoCrmModo } from '../components/crm/CrmPeriodoGlobal';
import { calcularRangoCrm } from '../utils/crmPeriodo';
import { FinanzasGraficos } from '../components/finance/FinanzasGraficos';
import { TrendChart } from '../components/dashboard/TrendChart';
import { anulacionesBackend } from '../services/anulacionesBackend';
import { crmBackend, type CrmHistorialFinanciero, type CrmHistorialCobro } from '../services/crmBackend';
import { SeparacionesFinanzasPanel } from '../components/finance/SeparacionesFinanzasPanel';
import { CuotasFinanzasPanel } from '../components/finance/CuotasFinanzasPanel';
import { VentasFinanzasPanel } from '../components/finance/VentasFinanzasPanel';
import { AsesoresFinanzasPanel, descargarVoucherAsesor } from '../components/finance/AsesoresFinanzasPanel';
import { AmortizacionesFinanzasPanel } from '../components/finance/AmortizacionesFinanzasPanel';

const money=(n:number,moneda:string)=>new Intl.NumberFormat('es-PE',{style:'currency',currency:moneda,minimumFractionDigits:2,maximumFractionDigits:2}).format(n);
const conceptos:Record<string,string>={TODOS:'Todos',SEPARACION:'Separaciones',INICIAL:'Iniciales',CUOTA:'Cuotas',CONTADO:'Contado',PREPAGOS:'Amortizaciones y liquidaciones',INGRESO_RECUP_COMISION:'Recuperaciones de comisiones'};
const nombresConcepto:Record<string,string>={...conceptos,SEPARACION:'Separación',INICIAL:'Inicial',CUOTA:'Cuota',FINANCIAMIENTO:'Financiamiento por clasificar',VENTA:'Venta por clasificar',OTRO:'Cobro por clasificar',AMORTIZACION_CUOTA:'Amortización · Reducir cuota',AMORTIZACION_PLAZO:'Amortización · Reducir plazo',LIQUIDACION_ANTICIPADA:'Liquidación anticipada'};
const TAMANO_PAGINA=15;
const hoyLima=()=>new Intl.DateTimeFormat('en-CA',{timeZone:'America/Lima',year:'numeric',month:'2-digit',day:'2-digit'}).formatToParts(new Date()).filter(p=>p.type==='year'||p.type==='month'||p.type==='day').reduce((a,p)=>({...a,[p.type]:p.value}),{} as Record<string,string>);
const fechaHoy=()=>{const f=hoyLima();return f.year+'-'+f.month+'-'+f.day;};
const diaAnterior=(iso:string)=>{const d=new Date(iso.slice(0,10)+'T00:00:00Z');d.setUTCDate(d.getUTCDate()-1);return d.toISOString().slice(0,10);};
const hora=(v:string|null|undefined)=>v?new Date(v).toLocaleTimeString('es-PE',{timeZone:'America/Lima',hour:'2-digit',minute:'2-digit'}):'—';
const opcionesIngresos=[
 {id:'separaciones',label:'Separaciones',description:'Comprobantes y conciliación',icon:House},
 {id:'ventas',label:'Ventas',description:'Iniciales y pagos al contado',icon:Receipt},
 {id:'cuotas',label:'Cuotas',description:'Cobros y vencimientos',icon:CalendarDays},
 {id:'amortizaciones',label:'Amortizaciones',description:'Atención y diagnóstico',icon:Wallet}
] as const;
const esEfectivo=(metodo:string|null)=>metodo?.trim().toLocaleLowerCase('es-PE')==='efectivo';
const estados:Record<string,string>={TODOS:'Todos los estados',CONFIRMADO:'Confirmado',REGISTRADO:'En revisión',RECHAZADO:'Rechazado',SIN_EFECTO:'Sin efecto',DEVUELTO:'Devuelto',DEVUELTO_PARCIAL:'Devuelto parcialmente',RETENIDO:'Retenido',LIQUIDACION_ASOCIADA:'Liquidación asociada'};
const fecha=(v:string|null)=>v?new Date(v).toLocaleDateString('es-PE',{timeZone:'America/Lima'}):'—';
const estadoVisible=(item:CrmHistorialCobro)=>item.direccion==='EGRESO'&&item.estado==='REGISTRADO'?'Pendiente':estados[item.estadoPresentacion??item.estado]??(item.estado==='ANULADO'?'Sin efecto':item.estado);
const tono=(e:string)=>e==='CONFIRMADO'?'bg-emerald-50 text-emerald-700 border-emerald-200':e==='ANULADO'?'bg-rose-50 text-rose-700 border-rose-200':e==='REGISTRADO'?'bg-amber-50 text-amber-800 border-amber-200':'';

export function Finance() {
  const {can}=useAuth();
  const [tab,setTab]=useState('movimientos');
  const [subtab,setSubtab]=useState('separaciones');
  const [egreso,setEgreso]=useState<'anulaciones'|'asesores'>('anulaciones');
  const location=useLocation();
  useEffect(()=>{const p=new URLSearchParams(location.search);const s=p.get('subtab');if((p.get('tab')==='asesores'||p.get('tab')==='egresos')&&can('finance.view')){setTab('egresos');setEgreso(p.get('tab')==='asesores'||s==='asesores'?'asesores':'anulaciones');return;}if(p.get('tab')==='ingresos'&&s&&opcionesIngresos.some(x=>x.id===s)){setTab('ingresos');setSubtab(s);}},[location.key,location.search]);
  const [direccion,setDireccion]=useState('TODOS');
  const [buscar,setBuscar]=useState('');
  const [consulta,setConsulta]=useState('');
  const [pagina,setPagina]=useState(1);
  const [revision,setRevision]=useState(0);
  const actualizarResumen=useCallback(()=>setRevision(n=>n+1),[]);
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
  const moneda='PEN'; // Moneda operativa; API y exportación conservan multimoneda.
  const [exportando,setExportando]=useState(false);
  const [progresoExport,setProgresoExport]=useState('');
  const [periodoModo,setPeriodoModo]=useState<PeriodoCrmModo>('MES');
  const [fechaReferencia,setFechaReferencia]=useState(fechaHoy);
  const [fechaDesde,setFechaDesde]=useState(fechaHoy);
  const [fechaHasta,setFechaHasta]=useState(fechaHoy);
  const rango=useMemo(()=>calcularRangoCrm(periodoModo,fechaReferencia,fechaDesde,fechaHasta),[periodoModo,fechaReferencia,fechaDesde,fechaHasta]);
  const [global,setGlobal]=useState<CrmHistorialFinanciero|null>(null);
  const [cargandoGlobal,setCargandoGlobal]=useState(true);
  const [errorGlobal,setErrorGlobal]=useState<string|null>(null);
  const [detalle,setDetalle]=useState<CrmHistorialCobro|null>(null);
  const [leyendo,setLeyendo]=useState(false);
  const [grafico,setGrafico]=useState(true);
  const [catalogo,setCatalogo]=useState<{proyectos:string[];monedas:string[];cuentas:{id:number;nombre:string}[];egresos:{codigo:string;nombre:string}[]}>({proyectos:[],monedas:['PEN'],cuentas:[],egresos:[]});
  const invalido=Boolean(desde&&hasta&&desde>hasta);
  useEffect(()=>{
    if(!rango){setGlobal(null);setCargandoGlobal(false);setErrorGlobal(null);return;}
    let vigente=true;
    setCargandoGlobal(true);setGlobal(null);setErrorGlobal(null);
    void crmBackend.listarHistorialFinanciero({desde:rango.desde.slice(0,10),hasta:diaAnterior(rango.hastaExclusivo),moneda,pagina:1,tamano:1,periodo:true})
      .then(r=>{if(vigente){setGlobal(r);setCatalogo(c=>({...c,monedas:r.monedas,egresos:r.conceptosEgreso??[]}));}})
      .catch(e=>{if(vigente)setErrorGlobal(e instanceof Error?e.message:'No se pudo cargar el resumen financiero.');})
      .finally(()=>{if(vigente)setCargandoGlobal(false);});
    return ()=>{vigente=false;};
  },[rango,moneda,revision]);
  useEffect(()=>{
    const timer=window.setTimeout(()=>{setPagina(1);setConsulta(buscar.trim().slice(0,120));},350);
    return ()=>window.clearTimeout(timer);
  },[buscar]);
  useEffect(()=>{
    if((tab!=='movimientos'&&tab!=='egresos')||(tab==='egresos'&&egreso==='asesores')||invalido)return;
    let vigente=true;
    setCargando(true);setError(null);
    void crmBackend.listarHistorialFinanciero({busqueda:consulta,concepto:tab==='egresos'?'DEVOLUCION_ANULACION':concepto,estado,desde:desde||undefined,hasta:hasta||undefined,proyecto,moneda:'TODAS',pagina,tamano:TAMANO_PAGINA,metodo,idCuenta:cuenta||undefined,direccion:tab==='egresos'?'EGRESO':direccion})
      .then(r=>{if(vigente){setCatalogo({proyectos:r.proyectos,monedas:r.monedas,cuentas:r.cuentasFiltro??[],egresos:r.conceptosEgreso??[]});if(pagina>r.paginas){setPagina(Math.max(1,r.paginas));return;}setDatos(r);}})
      .catch(e=>{if(vigente){setDatos(null);setError(e instanceof Error?e.message:'No se pudo cargar Finanzas.');}})
      .finally(()=>{if(vigente)setCargando(false);});
    return ()=>{vigente=false;};
  },[tab,egreso,consulta,concepto,estado,desde,hasta,proyecto,pagina,revision,invalido,metodo,cuenta,direccion]);
  const resumen=!cargandoGlobal&&rango?global?.resumen:null;
  const limpiar=()=>{setDireccion('TODOS');setBuscar('');setConsulta('');setConcepto('TODOS');setEstado('TODOS');setDesde('');setHasta('');setProyecto('');setMetodo('TODOS');setCuenta('');setPagina(1);setRevision(n=>n+1);};
  const abrirVoucher=async(item:CrmHistorialCobro)=>{
    const asesor=/^ASE-FIN-([0-9]+)$/.exec(item.codigo);if(leyendo||(!asesor&&!item.idVoucher&&!(item.idSolicitud&&item.idEvidencia)))return;
    setLeyendo(true);
    try{
      if(asesor){await descargarVoucherAsesor(Number(asesor[1]),item.comprobante??'comprobante');return;}
      const descarga=item.direccion==='EGRESO'&&item.idSolicitud&&item.idEvidencia?(await anulacionesBackend.prepararLectura(item.idSolicitud,item.idEvidencia)).urlLectura:item.idVoucher?(item.tipo==='SEPARACION'?await crmBackend.prepararLecturaVoucherSeparacion(item.idVoucher):await crmBackend.prepararLecturaVoucherCuota(item.idVoucher))?.urlDescarga:null;
      if(!descarga)throw new Error('No hay archivo autorizado disponible.');
      const url=new URL(descarga);
      if(url.protocol!=='https:')throw new Error('El enlace no es seguro.');
      window.open(url.href,'_blank','noopener,noreferrer');
    }catch(e){toast.error('No se pudo abrir el comprobante',{description:e instanceof Error?e.message:'Revise el archivo.'});}
    finally{setLeyendo(false);}
  };
  const exportar=async()=>{
    if(!rango||exportando)return;
    setExportando(true);setProgresoExport('Preparando…');
    try{const {exportarFinanzas}=await import('../utils/finanzasExportExcel');await exportarFinanzas(tab==='ingresos'?'ingresos':tab==='egresos'?'egresos':'movimientos',rango.desde.slice(0,10),diaAnterior(rango.hastaExclusivo),['PEN'],setProgresoExport);toast.success('Reporte Excel generado');}
    catch(e){toast.error('No se pudo exportar',{description:e instanceof Error?e.message:'Error al generar Excel.'});}
    finally{setExportando(false);setProgresoExport('');}
  };
  const items=[
    {id:'movimientos',label:'Historial financiero'},
    ...(can('finance.view')?[{id:'ingresos',label:'Ingresos'},{id:'egresos',label:'Egresos'}]:[])
  ];
  return <div>
    <PageHeader title="Finanzas" description="Historial financiero, gestión de ingresos y egresos. Los saldos por cobrar se consultan en Financiamiento y pagos."/>
    <div className="mt-4">
      <CrmPeriodoGlobal descripcion="Actualiza indicadores y gráficos; las tablas conservan sus fechas propias." modo={periodoModo} onModoChange={setPeriodoModo} fechaReferencia={fechaReferencia} onFechaReferenciaChange={setFechaReferencia} fechaDesde={fechaDesde} onFechaDesdeChange={setFechaDesde} fechaHasta={fechaHasta} onFechaHastaChange={setFechaHasta}/>
    </div>
    <Tabs className="mb-5" active={tab} onChange={id=>{setTab(id);setDireccion('TODOS');limpiar();}} items={items}/>
    {<>
    <section className="mb-5">
      <div className="mb-3 flex flex-wrap items-center justify-between gap-3">
        <div><h2 className="text-sm font-semibold text-brand-900">{tab==='ingresos'?'Resumen de ingresos':tab==='egresos'?'Resumen de egresos':'Resumen financiero'}</h2><p className="mt-1 text-xs text-brand-400">Indicadores en soles (PEN) del período seleccionado. Movimientos confirmados por fecha de confirmación.</p></div>
        <div className="flex items-center gap-2">
          <span className="rounded-full border border-brand-100 bg-brand-50 px-3 py-1 text-xs font-medium text-brand-700">{periodoModo==='RANGO'?fechaDesde+' — '+fechaHasta:({HOY:'Día',SEMANA:'Semana',MES:'Mes',ANIO:'Año'}[periodoModo])+' · '+fechaReferencia}</span>
          <Button icon={Download} disabled={exportando||!rango||cargandoGlobal||Boolean(errorGlobal)} onClick={()=>void exportar()}>{exportando?progresoExport:tab==='egresos'?'Exportar todos los egresos':'Exportar Excel'}</Button>
        </div>
      </div>
      {!rango&&<p role="alert" className="mb-3 text-xs text-rose-700">Selecciona un período global válido.</p>}
      {errorGlobal&&<Alert tone="danger" title="Error al consultar indicadores">{errorGlobal}</Alert>}
      <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
        {[
          ...(tab!=='egresos'?[{nombre:'Ingresos confirmados',valor:resumen?.confirmado,icon:ArrowDownLeft,color:'bg-emerald-50 text-emerald-700',descripcion:'Cobros efectivamente confirmados'}]:[]),
          ...(tab!=='ingresos'?[{nombre:'Egresos confirmados',valor:resumen?.egresos,icon:ArrowUpRight,color:'bg-rose-50 text-rose-700',descripcion:'Desembolsos acreditados'}]:[]),
          ...(tab==='movimientos'?[{nombre:'Flujo neto',valor:resumen?.neto,icon:Wallet,color:'bg-blue-50 text-blue-700',descripcion:'Ingresos menos egresos del período'}]:[]),
          ...(tab!=='egresos'?[{nombre:'Cobros por revisar',valor:resumen?.registrado,icon:Clock,color:'bg-amber-50 text-amber-700',descripcion:'Importes registrados sin confirmar'}]:[]),
          ...(tab!=='ingresos'?[{nombre:'Egresos pendientes',valor:resumen?.egresosPendientes,icon:Receipt,color:'bg-amber-50 text-amber-700',descripcion:'Desembolsos pendientes de confirmar'}]:[]),
          ...(tab!=='egresos'?[{nombre:'Pagos rechazados',valor:resumen?.rechazado,icon:XCircle,color:'bg-rose-50 text-rose-700',descripcion:'Pagos con vouchers Rechazados por errores detectados; el dinero no ingresó'}]:[]),
          ...(tab==='egresos'?[{nombre:'Devoluciones por anulación',valor:resumen&&global?.graficos?global.graficos.filter(g=>g.grupo==='egresosFuente'&&g.nombre==='Anulaciones').reduce((n,g)=>n+g.monto,0):undefined,icon:RefreshCwIcon,color:'bg-violet-50 text-violet-700',descripcion:'Reintegros acreditados; incluidos en egresos confirmados'}]:[])
        ].map(a=>{const Icon=a.icon;return <div key={a.nombre} className="rounded-xl border border-brand-100 bg-white p-4 shadow-sm transition-shadow hover:shadow-md">
          <div className="mb-4 flex items-start justify-between gap-2"><span className="text-xs font-semibold text-brand-700">{a.nombre}</span><div className={'rounded-lg p-2 '+a.color}><Icon className="h-5 w-5" aria-hidden="true"/></div></div>
          <p className="text-2xl font-bold tabular-nums text-brand-950 sm:text-3xl">{a.valor===undefined?'—':money(a.valor,moneda)}</p>
          <p className="mt-2 text-xs text-brand-400">{a.descripcion}</p>
        </div>})}
      </div>
    </section>
    <div className="mb-5">
      <Card className="my-3">
        <CardHeader title={tab==='ingresos'?'Evolución de ingresos':tab==='egresos'?'Evolución de egresos':'Evolución de ingresos y egresos'} description="Movimientos confirmados dentro del período global seleccionado."
          actions={<Button size="sm" aria-expanded={grafico} onClick={()=>setGrafico(v=>!v)}>{grafico?'Ocultar gráfico':'Ver gráfico'}</Button>}/>
        {grafico&&rango&&!cargandoGlobal&&global?.meses?.length?<div className="p-4"><TrendChart data={global.meses.map(m=>({mes:m.mes,confirmado:m.confirmado,egresos:m.egresos,neto:m.confirmado-m.egresos}))} series={tab==='egresos'?[{key:'egresos',label:'Egresos',type:'bar',color:'#dc5959'}]:tab==='ingresos'?[{key:'confirmado',label:'Ingresos',type:'bar',color:'#4cbb17'}]:[{key:'confirmado',label:'Ingresos',type:'bar',color:'#4cbb17'},{key:'egresos',label:'Egresos',type:'bar',color:'#dc5959'},{key:'neto',label:'Flujo neto',type:'line',color:'#4383b7'}]} height={180} valuePrefix={moneda==='PEN'?'S/ ':moneda+' '}/></div>:null}
      </Card>
      {grafico&&rango&&!cargandoGlobal&&global&&<FinanzasGraficos datos={global} tab={tab} moneda={moneda}/>}
    </div>
    </>}
    {tab==='egresos'&&<div className="mb-4"><h2 className="mb-3 text-sm font-semibold text-brand-900">Gestión de egresos</h2><div className="grid grid-cols-1 gap-3 sm:grid-cols-2" role="group" aria-label="Gestión de egresos">{([{id:'anulaciones',label:'Egresos por anulaciones contractuales',description:'Devoluciones y comprobantes',icon:Receipt},{id:'asesores',label:'Pago de remuneraciones',description:'Liquidaciones del personal y asesores',icon:Wallet}] as const).map(o=>{const activa=egreso===o.id;const Icon=o.icon;return <button key={o.id} type="button" aria-pressed={activa} onClick={()=>{setEgreso(o.id);limpiar();}} className={'flex items-center gap-3 rounded-xl border p-4 text-left shadow-sm transition hover:shadow-md focus-visible:outline focus-visible:outline-2 focus-visible:outline-brand-600 '+(activa?'border-brand-900 bg-brand-900 text-white':'border-brand-100 bg-white text-brand-900 hover:border-brand-300')}><span className={'flex h-11 w-11 shrink-0 items-center justify-center rounded-lg '+(activa?'bg-white/10 text-white':'bg-blue-50 text-blue-700')}><Icon className="h-5 w-5"/></span><span className="min-w-0 flex-1"><span className="block text-sm font-semibold">{o.label}</span><span className={'mt-1 block text-xs '+(activa?'text-brand-200':'text-brand-400')}>{o.description}</span></span>{activa?<CheckCircle className="h-5 w-5 shrink-0 text-green-400"/>:<ChevronRight className="h-4 w-4 shrink-0 text-brand-400"/>}</button>})}</div></div>}
    {tab==='egresos'&&egreso==='asesores'&&<AsesoresFinanzasPanel onCambio={actualizarResumen}/>}
    {(tab==='movimientos'||(tab==='egresos'&&egreso==='anulaciones'))&&<>
      <Card>
        <CardHeader title={tab==='egresos'?'Egresos por anulaciones contractuales':'Historial de movimientos'} description="Orden cronológico descendente por fecha de operación, confirmación o rechazo. Las tablas muestran todas las monedas y tienen sus propios filtros."
          />
        <div className="space-y-3 border-b border-brand-100 px-4 py-3">
          {tab==='movimientos'&&<div className="flex flex-wrap items-center gap-2">
            <Select className="w-full sm:w-[220px]" aria-label="Tipo de movimiento" value={direccion} onChange={e=>{setDireccion(e.target.value);setConcepto('TODOS');setMetodo('TODOS');setEstado('TODOS');setPagina(1);}}><option value="TODOS">Todos los movimientos</option><option value="INGRESO">Ingresos</option><option value="EGRESO">Egresos</option></Select>
          </div>}
          <div className="flex flex-wrap gap-1.5">
            {tab!=='egresos'&&Object.entries({...((direccion==='EGRESO')?{TODOS:'Todos'}:conceptos),...((direccion!=='INGRESO')?Object.fromEntries(catalogo.egresos.map(c=>[c.codigo,c.nombre])):{})}).map(([key,label])=><button key={key} type="button" aria-pressed={concepto===key}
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
          <Table showOverflowHint={false} columnWidths={[165,215,190,230,135,155,115,125,80]}
            head={<><TH>Fecha</TH><TH>Movimiento / persona</TH><TH>Concepto</TH><TH>Proyecto / lote</TH><TH>Método</TH><TH>Cuenta financiera</TH><TH align="right">Importe</TH><TH>Estado</TH><TH>Detalle</TH></>}>
            {datos?.items.map(item=><TR key={item.claveFila??item.idPago}>
              <TD className="whitespace-normal align-top leading-tight">{fecha(item.estadoPresentacion==='RECHAZADO'?item.fechaOrdenHora??item.fechaOperacion:item.fechaOperacion)}<span className="mt-1 block whitespace-normal break-words text-xs leading-relaxed text-brand-500">{item.fechaConfirmacion?'Confirm. '+(fecha(item.fechaConfirmacion)!==fecha(item.fechaOperacion)?fecha(item.fechaConfirmacion)+' ':'')+hora(item.fechaConfirmacion):item.estadoPresentacion==='RECHAZADO'?'Rechazo '+hora(item.fechaOrdenHora??item.fechaOperacion):'Registro '+hora(item.fechaOperacion)}</span></TD>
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
        {detalle.estadoPresentacion==='RECHAZADO'&&<Alert tone="warning" title="Motivo del rechazo">{detalle.motivoRechazo??'Comprobante rechazado.'} No constituye ingreso confirmado ni egreso.</Alert>}
        {detalle.origen==='DECLARADO_VENTA'&&<Alert tone="info" title="Importe declarado de venta">Pendiente de revisión o conciliación. No es un pago confirmado. Consulta sus comprobantes en Ventas.</Alert>}
        <dl className="grid grid-cols-1 gap-3 sm:grid-cols-2">
          {[
            [detalle.direccion==='EGRESO'?'Beneficiario':'Cliente',detalle.cliente],['Proyecto',detalle.proyecto],['Lote',detalle.lote],
            ...(detalle.reserva?[['Código de separación',detalle.reserva]]:[]),...(detalle.venta?[['Venta',detalle.venta]]:[]),
            ['Método de pago',detalle.metodoPago],[detalle.direccion==='EGRESO'?'Cuenta de origen':'Cuenta receptora',detalle.cuentaReceptora],
            ['N.º operación',esEfectivo(detalle.metodoPago)?'No aplica':detalle.referencia],
            [detalle.estadoPresentacion==='RECHAZADO'?'Fecha de rechazo':detalle.origen==='DECLARADO_VENTA'?'Fecha de registro':'Fecha de operación',fecha(detalle.estadoPresentacion==='RECHAZADO'?detalle.fechaOrdenHora??detalle.fechaOperacion:detalle.fechaOperacion)],['Fecha de confirmación',detalle.fechaConfirmacion?fecha(detalle.fechaConfirmacion)+' '+hora(detalle.fechaConfirmacion):'—'],
            ...(detalle.direccion==='EGRESO'?[]:[[detalle.tipo==='SEPARACION'?'Importe aplicado a venta':'Monto aplicado',money(detalle.montoAplicado,detalle.moneda)],['Estado del voucher',detalle.estadoVoucher],['Código voucher',detalle.comprobanteVisible??detalle.comprobante]])
          ].map(([label,value])=><div key={label} className="min-w-0 border-b border-brand-100 pb-2"><dt className="text-xs text-brand-500">{label}</dt><dd className="mt-0.5 break-words text-sm font-medium text-brand-900">{value??'—'}</dd></div>)}
        </dl>
        {(/^ASE-FIN-[0-9]+$/.test(detalle.codigo)||(detalle.idVoucher&&['SEPARACION','FINANCIAMIENTO'].includes(detalle.tipo))||(detalle.idSolicitud&&detalle.idEvidencia&&can('annulments.view')))?<Button icon={FileTextIcon} disabled={leyendo} onClick={()=>void abrirVoucher(detalle)}>{leyendo?'Consultando…':'Ver comprobante'}</Button>:<p className="text-xs text-brand-500">No hay comprobante disponible para consulta con los permisos actuales.</p>}
      </div>}
    </Modal>
    {tab==='ingresos'&&<Gate permission="finance.view">
      <div className="mb-4"><h2 className="mb-3 text-sm font-semibold text-brand-900">Gestión de ingresos</h2>
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 xl:grid-cols-4" role="group" aria-label="Gestión de ingresos">
          {opcionesIngresos.map(o=>{const Icon=o.icon;const activa=subtab===o.id;return <button key={o.id} type="button" aria-pressed={activa} onClick={()=>setSubtab(o.id)} className={'flex items-center gap-3 rounded-xl border p-4 text-left shadow-sm transition hover:shadow-md focus-visible:outline focus-visible:outline-2 focus-visible:outline-brand-600 '+(activa?'border-brand-900 bg-brand-900 text-white':'border-brand-100 bg-white text-brand-900 hover:border-brand-300')}>
            <span className={'flex h-11 w-11 shrink-0 items-center justify-center rounded-lg '+(activa?'bg-white/10 text-white':'bg-blue-50 text-blue-700')}><Icon className="h-5 w-5" aria-hidden="true"/></span>
            <span className="min-w-0 flex-1"><span className="block text-sm font-semibold">{o.label}</span><span className={'mt-1 block text-xs '+(activa?'text-brand-200':'text-brand-400')}>{o.description}</span></span>
            {activa?<CheckCircle className="h-5 w-5 shrink-0 text-green-400" aria-hidden="true"/>:<ChevronRight className="h-4 w-4 shrink-0 text-brand-400" aria-hidden="true"/>}
          </button>})}
        </div>
      </div>
      {subtab==='separaciones'&&<SeparacionesFinanzasPanel onCambio={actualizarResumen}/>}{subtab==='ventas'&&<VentasFinanzasPanel onCambio={actualizarResumen}/>}{subtab==='cuotas'&&<CuotasFinanzasPanel onCambio={actualizarResumen}/>}
      {subtab==='amortizaciones'&&<AmortizacionesFinanzasPanel/>}
    </Gate>}

  </div>;
}
