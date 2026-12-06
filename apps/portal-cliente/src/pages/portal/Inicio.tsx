import {avanceCapital,liquidacionVersionada,saldoVersionado} from '../../utils/estadoFinancieroPrepago';
import {useEffect,useState} from 'react';
import {Link, useNavigate} from 'react-router-dom';
import {
  Building2Icon,CalendarClockIcon,ChartNoAxesCombinedIcon,CheckCircle2Icon,WalletIcon,MapPinnedIcon,ArrowRightIcon,
  FileTextIcon
} from 'lucide-react';
import {ProyectoCarousel} from '../../components/portal/ProyectoCarousel';
import {AlertasPanel} from '../../components/portal/AlertasPanel';
import {Card,CardHeader} from '../../components/ui/Card';
import {portalCoreGet} from '../../lib/portalCoreApi';
import {ApiError} from '../../lib/apiClient';
import type {PortalOperacionReal,PortalResumenReal} from '../../types/portal-resumen';
import {formatCurrency,formatDate,formatArea} from '../../utils/format';
import {indicadoresInicio} from '../../utils/indicadoresInicio';
import {rutaMiLote} from '../../utils/seleccionLote';

const money=(value:number)=>formatCurrency(value);
function VistaOperacion({operacion}: {operacion:PortalOperacionReal}) {
  const fin=operacion.financiamiento;
  const versionado=fin?.prepago??operacion.prepago;
  const avance=versionado?avanceCapital(versionado):null;
  return <Card as="section" className="relative isolate cursor-pointer transition-shadow hover:border-brass-400 hover:shadow-lg focus-within:border-brass-400">
    <Link to={rutaMiLote(operacion.id_venta)} aria-label={`Ver mi lote ${operacion.codigo_lote} · ${operacion.codigo_venta}`} className="absolute inset-0 z-10 rounded-card focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ink-700"/>
    <CardHeader
      title={operacion.proyecto}
      description={`${operacion.codigo_venta} · ${operacion.estado_venta}`}
      icon={<Building2Icon className="h-5 w-5"/>}
      action={<span className="inline-flex items-center gap-1 text-xs font-semibold text-ink-700">Ver mi lote <ArrowRightIcon className="h-4 w-4"/></span>}
    />
    <div className="grid gap-4 p-4 sm:p-5 2xl:grid-cols-2">
      <div className="space-y-3">
        <h3 className="text-sm font-semibold text-ink-800">Mi operación inmobiliaria</h3>
        <dl className="grid grid-cols-2 gap-x-3 gap-y-3 text-sm">
          <div><dt className="text-xs text-slateux-500">Manzana y lote</dt>
            <dd className="font-medium">{operacion.manzana??'—'} · {operacion.numero_lote}</dd>
          </div>
          <div><dt className="text-xs text-slateux-500">Etapa</dt>
            <dd className="font-medium">{operacion.etapa??'No registrada'}</dd>
          </div>
          <div><dt className="text-xs text-slateux-500">Área</dt>
            <dd className="font-medium">{formatArea(operacion.area_m2)}</dd>
          </div>
          <div><dt className="text-xs text-slateux-500">Precio pactado</dt>
            <dd className="font-medium">{money(operacion.precio_venta)}</dd>
          </div>
        </dl>
        <p className="text-xs text-slateux-500">
          {([operacion.distrito,operacion.provincia,operacion.departamento]
            .filter(Boolean)).join(', ')}
        </p>
      </div>
      {operacion.estado_venta==='ANULADA'?(
        <div className="rounded-field border border-slateux-200 bg-slateux-50 p-4"><p className="font-semibold text-ink-800">Operación anulada</p><p className="mt-2 text-xs text-slateux-600">Consulta tu historial y documentos disponibles.</p></div>
      ):operacion.modalidad==='CONTADO'?(
        operacion.pago_contado_completo===true?<div className="flex min-h-[142px] flex-col items-center justify-center rounded-field border border-success-200 bg-success-50 p-5 text-center"><span className="flex h-14 w-14 items-center justify-center rounded-full bg-white text-success-700 shadow-sm"><CheckCircle2Icon className="h-9 w-9"/></span><h3 className="mt-3 text-lg font-bold text-success-700">Pago completo</h3><p className="mt-1 text-xs text-success-700">Compra al contado · Sin cronograma de cuotas</p></div>:<div className="flex flex-col justify-center rounded-field border border-warn-200 bg-warn-50 p-4"><p className="text-xs font-semibold uppercase tracking-wide text-warn-700">Compra al contado</p><h3 className="mt-2 font-semibold text-warn-700">Pago pendiente de validación</h3><p className="mt-2 text-xs leading-relaxed text-warn-700">No requiere cronograma. Finanzas aún no ha acreditado el pago completo.</p></div>
      ):!fin&&versionado?(
        <div className="rounded-field border border-slateux-200 bg-slateux-50 p-4"><h3 className="font-semibold text-ink-800">{liquidacionVersionada(versionado)?'Financiamiento liquidado':'Financiamiento por verificar'}</h3><p className="mt-2 text-sm">Saldo exigible e inicial: {money(saldoVersionado(versionado))}</p><p className="mt-1 text-xs text-slateux-600">Ahorro de intereses: {money(versionado.ahorroIntereses)} · V{versionado.version}</p></div>
      ):!fin?(
        <div className="rounded-field border border-warn-200 bg-warn-50 p-4">
          <p className="text-sm font-semibold text-warn-700">
            Sin cronograma financiero vigente disponible
          </p>
          <p className="mt-2 text-xs leading-relaxed text-warn-700">
            El cronograma solo aparece cuando el contrato está firmado,
            vigente y su plan de pagos está activo. No se mostrarán cuotas
            simuladas ni una deuda estimada.
          </p>
        </div>
      ):(
        <div className="rounded-field border border-slateux-200 bg-slateux-50 p-4">
          <div className="flex items-center gap-2 text-ink-800">
            <ChartNoAxesCombinedIcon className="h-4 w-4"/>
            <h3 className="text-sm font-semibold">Financiamiento vigente</h3>
          </div>
          <div className="mt-3 grid grid-cols-2 gap-3">
            <Dato label="Capital financiado" value={money(fin.capitalFinanciado)}/>
            <Dato label="Interés total pactado" value={money(fin.interesTotalPactado)}/>
            <Dato label="Cuotas abonadas" value={`${fin.cuotasPagadas} de ${fin.numeroCuotas}`}/>
            <Dato label="Saldo de cuotas" value={money(fin.saldoCuotas)}/>
            <Dato label="Saldo de inicial adicional" value={money(fin.saldoInicial)}/>
            <Dato label="Saldo total pendiente" value={money(versionado?saldoVersionado(versionado):fin.saldoTotal)} destacado/>
            {versionado&&<><Dato label="Capital pendiente" value={versionado.capitalPendiente==null?'Por conciliar':money(versionado.capitalPendiente)}/><Dato label="Avance de capital" value={avance==null?'Por conciliar':avance.toFixed(1)+'%'}/><Dato label="Ahorro de intereses" value={money(versionado.ahorroIntereses)}/></>}
          </div>
          <p className="mt-3 text-xs text-slateux-600">
            Reserva acreditada: {money(fin.reservaAcreditada)}.
            Se muestra por separado y no se descuenta por segunda vez.
          </p>
          <p className="mt-1 text-xs text-slateux-600">
            Tasa contractual mensual: {fin.tasaInteresMensualPct}%.
            Los importes provienen de aplicaciones confirmadas.
          </p>
        </div>
      )}
    </div>
    {operacion.estado_venta!=='ANULADA'&&operacion.modalidad!=='CONTADO'&&fin?.proximaCuota&&(
      <div className="flex flex-wrap items-center justify-between gap-3 border-t border-slateux-200 px-5 py-4">
        <div>
          <p className="flex items-center gap-2 text-sm font-semibold text-ink-800">
            <CalendarClockIcon className="h-4 w-4"/>
            Próxima cuota con saldo: n.º {fin.proximaCuota.numero}
          </p>
          <p className="mt-1 text-xs text-slateux-600">
            Vence el {formatDate(fin.proximaCuota.fechaVencimiento)} ·
            saldo {money(fin.proximaCuota.saldo)} ·
            estado {fin.proximaCuota.estado.toLowerCase()}
          </p>
        </div>
        <Link to="/portal/cronograma" className="relative z-20 text-sm font-semibold text-ink-700 underline-offset-4 hover:underline">
          Ver cronograma
        </Link>
      </div>
    )}
  </Card>;
}
function Dato({label,value,destacado=false}:{
 label:string;value:string;destacado?:boolean;
}) {
 return <div>
   <dt className="text-xs text-slateux-500">{label}</dt>
   <dd className={`mt-1 text-sm font-semibold tabular-nums ${destacado?'text-ink-900':'text-ink-700'}`}>{value}</dd>
 </div>;
}
export function Inicio() {
  const navigate=useNavigate();
  const [datos,setDatos]=useState<PortalResumenReal|null>(null);
  const [error,setError]=useState<string|null>(null);
  const [cargando,setCargando]=useState(true);
  const [version,setVersion]=useState(0);
  useEffect(()=>{
    const controller=new AbortController();
    setCargando(true);setError(null);
    void portalCoreGet<PortalResumenReal>('/portal-cliente/resumen',controller.signal)
      .then(x=>{if(!controller.signal.aborted)setDatos(x);})
      .catch((e:unknown)=>{
        if(controller.signal.aborted)return;
        if(e instanceof ApiError && e.status===401){
          navigate('/login',{replace:true});
          return;
        }
        setDatos(null);
        setError(e instanceof Error?e.message:'No fue posible consultar sus operaciones.');
      })
      .finally(()=>{if(!controller.signal.aborted)setCargando(false);});
    const foco=()=>setVersion(v=>v+1);
    window.addEventListener('focus',foco);
    return()=>{controller.abort();window.removeEventListener('focus',foco)};
  },[navigate,version]);
  const kpis=indicadoresInicio(datos?.operaciones??[]);
  const iconos={lotes:MapPinnedIcon,contado:CheckCircle2Icon,financiamiento:ChartNoAxesCombinedIcon,deuda:WalletIcon,cuotas:CalendarClockIcon};
  return <div className="min-w-0 space-y-6">
    <div className="flex flex-wrap items-end justify-between gap-3"><div className="min-w-0"><p className="text-xs font-bold uppercase tracking-[.18em] text-brass-600">Mi espacio MONOLITHE</p><h1 className="mt-1 break-words text-2xl font-bold text-ink-800 sm:text-3xl">{datos?'Bienvenido, '+datos.cliente.nombreMostrar:'Bienvenido a tu portal'}</h1><p className="mt-1 text-sm text-slateux-600">Consulta tus compras, documentos y próximos pagos en un solo lugar.</p></div><span className="rounded-full border border-brass-100 bg-brass-50 px-3 py-1.5 text-xs font-medium text-ink-700">Portal cliente</span></div>
    <ProyectoCarousel/>
    {!cargando&&!error&&datos&&kpis.length>0&&<div className="grid gap-3 [grid-template-columns:repeat(auto-fit,minmax(min(100%,180px),1fr))]">{kpis.map(k=>{const Icon=iconos[k.id];return <Card key={k.id} className="flex min-w-0 items-start gap-3 p-4"><span className={'flex h-10 w-10 shrink-0 items-center justify-center rounded-xl '+(k.id==='contado'?'bg-success-50 text-success-700':'bg-brass-50 text-brass-600')}><Icon className="h-5 w-5"/></span><div className="min-w-0"><p className="text-xs font-medium text-slateux-600">{k.label}</p><p className="mt-1 break-words text-xl font-bold tabular-nums text-ink-800">{k.id==='deuda'?money(k.value):k.value}</p>{k.detalle&&<p className="mt-1 text-[11px] text-slateux-600">{k.detalle}</p>}{k.id==='deuda'&&<p className="mt-1 text-[11px] text-slateux-500">Planes vigentes · saldo confirmado</p>}</div></Card>})}</div>}
    <div className="grid min-w-0 gap-5 xl:grid-cols-[minmax(0,1fr)_minmax(280px,340px)]"><div className="min-w-0 space-y-5">
    {cargando&&(
      <Card as="section" className="p-8">
        <p role="status" className="text-sm text-slateux-600">
          Consultando sus operaciones de forma segura…
        </p>
      </Card>
    )}
    {error&&(
      <Card as="section" className="border-danger-200 p-6">
        <h2 className="text-sm font-semibold text-danger-700">No se pudo cargar el resumen</h2>
        <p role="alert" className="mt-2 text-sm text-danger-700">{error}</p>
        <p className="mt-3 text-xs text-slateux-500">
          No se mostrarán importes de ejemplo mientras los datos reales no estén disponibles.
        </p>
      </Card>
    )}
    {!cargando&&!error&&datos&&(
      <>
        <h2 className="text-lg font-semibold text-ink-800">Mis compras</h2>
        {datos.operaciones.length===0?(
          <Card as="section" className="p-7">
            <h3 className="text-base font-semibold text-ink-800">
              Sin compras vinculadas a esta cuenta
            </h3>
            <p className="mt-2 text-sm text-slateux-600">
              Si ya formalizó una compra, comuníquese con MONOLITHE para
              verificar que su identidad esté vinculada al expediente de venta.
              No se puede consultar la operación de otra persona.
            </p>
          </Card>
        ):<>
          {datos.operaciones.map(op =>
            <VistaOperacion key={op.id_venta} operacion={op}/>
          )}

        </>}
      </>
    )}
    </div><aside className="min-w-0 space-y-4"><Card className="p-4"><h2 className="text-sm font-bold text-ink-800">Accesos rápidos</h2><div className="mt-3 grid gap-2">{[{to:'/portal/pagos',label:'Presentar comprobante',Icon:WalletIcon},{to:'/portal/cronograma',label:'Ver cronograma',Icon:CalendarClockIcon},{to:'/portal/documentos',label:'Mis documentos',Icon:FileTextIcon}].map(({to,label,Icon})=><Link key={to} to={to} className="flex min-w-0 items-center gap-2 rounded-field bg-ink-800 px-3 py-2.5 text-sm font-semibold text-white hover:bg-ink-700"><Icon className="h-4 w-4 shrink-0"/><span className="flex-1">{label}</span><ArrowRightIcon className="h-4 w-4 shrink-0"/></Link>)}</div></Card><AlertasPanel/></aside></div>
  </div>;
}
