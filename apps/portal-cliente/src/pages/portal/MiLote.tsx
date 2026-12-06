import {useEffect,useState} from 'react';
import {Link,useNavigate,useSearchParams} from 'react-router-dom';
import {
  CheckCircle2Icon,ClipboardListIcon,FileCheck2Icon,FileLock2Icon,
  LandPlotIcon,MapPinnedIcon,RefreshCwIcon,RulerIcon
} from 'lucide-react';
import {PageHeader} from '../../components/portal/PageHeader';
import {Card,CardHeader} from '../../components/ui/Card';
import {portalCoreGet} from '../../lib/portalCoreApi';
import {ApiError} from '../../lib/apiClient';
import type {
  PortalLotesContratosResponse,PortalLoteDetalle,
  PortalProyectoDetalle,PortalContratoDetalle
} from '../../types/portal-lotes-contratos';
import {formatArea,formatCurrency,formatDate} from '../../utils/format';
import {seleccionarOperacion} from '../../utils/seleccionLote';

function TextoFecha({fecha}: {fecha:string|null}) {
  return <>{fecha?formatDate(fecha):'No registrada'}</>;
}
function Item({nombre,valor}: {nombre:string;valor:React.ReactNode}) {
  return <div className="flex flex-col gap-1 border-b border-slateux-100 py-2.5 sm:flex-row sm:items-center sm:justify-between sm:gap-4">
    <dt className="text-[13px] text-slateux-500">{nombre}</dt>
    <dd className="text-[13.5px] font-medium text-ink-800 sm:text-right">{valor}</dd>
  </div>;
}
function FichaLote({lote}: {lote:PortalLoteDetalle}) {
  const metros=(n:number|null)=>n===null?'No registrado':`${n.toLocaleString('es-PE',{maximumFractionDigits:2})} m`;
  return <Card as="section">
    <CardHeader
      title={`${lote.manzana??lote.codigoManzana??'Manzana sin registrar'} · Lote ${lote.numero}`}
      description={`${lote.codigo} · Estado registrado: ${lote.estado}`}
      icon={<LandPlotIcon className="h-5 w-5"/>}
    />
    <dl className="px-5 py-2">
      <Item nombre="Etapa del proyecto" valor={lote.etapa??'No registrada'}/>
      <Item nombre="Área oficial del lote" valor={formatArea(lote.areaM2)}/>
      <Item nombre="Tipo de lote" valor={lote.tipo??'No registrado'}/>
      <Item nombre="Frente" valor={metros(lote.frenteM)}/>
      <Item nombre="Fondo" valor={metros(lote.fondoM)}/>
      <Item nombre="Lateral derecho" valor={metros(lote.lateralDerechoM)}/>
      <Item nombre="Lateral izquierdo" valor={metros(lote.lateralIzquierdoM)}/>
    </dl>
    <p className="px-5 pb-4 text-xs leading-relaxed text-slateux-500">
      Estas son las dimensiones registradas en el expediente. No se
      deduce un plano rectangular ni se calcula un área diferente a la oficial.
    </p>
  </Card>;
}
function FichaProyecto({proyecto}: {proyecto:PortalProyectoDetalle}) {
  const ubicacion=[proyecto.distrito,proyecto.provincia,proyecto.departamento,proyecto.pais]
    .filter(Boolean).join(', ');
  return <Card as="section" className="self-start">
    <CardHeader
      title={proyecto.nombre}
      description={proyecto.codigo}
      icon={<MapPinnedIcon className="h-5 w-5"/>}
    />
    <dl className="px-5 py-2">
      <Item nombre="Ubicación" valor={ubicacion||'No registrada'}/>
      {proyecto.direccion&&<Item nombre="Dirección registrada" valor={proyecto.direccion}/>}
      {proyecto.referencia&&<Item nombre="Referencia" valor={proyecto.referencia}/>}
      <Item nombre="Área total del proyecto"
        valor={proyecto.areaTotalM2===null?'No registrada':formatArea(proyecto.areaTotalM2)}/>
      <Item nombre="Inicio programado" valor={<TextoFecha fecha={proyecto.fechaInicio}/>}/>
      <Item nombre="Fin estimado" valor={<TextoFecha fecha={proyecto.fechaFinEstimada}/>}/>
    </dl>
    <div className="pb-3"/>
  </Card>;
}
function Contrato({c}: {c:PortalContratoDetalle}) {
  const tieneFirma=Boolean(c.fechaFirma);
  const firmadoVigente=tieneFirma&&c.estado==='VIGENTE';
  const disponibles=c.documentosPublicados+c.anexosPublicados;
  return <li className="rounded-field border border-slateux-200 bg-white p-4 sm:p-5">
    <div className="flex flex-wrap items-start justify-between gap-3">
      <div className="min-w-0">
        <p className="text-sm font-semibold text-ink-800">
          {c.tipo??'Contrato'} · {c.codigo}
        </p>
        <p className="mt-1 text-xs text-slateux-600">Número: {c.numero??'No asignado'}</p>
      </div>
      <span className={`rounded-full px-3 py-1 text-xs font-semibold ${firmadoVigente?
        'bg-success-50 text-success-700':'bg-warn-50 text-warn-700'}`}>
        {firmadoVigente?'Vigente y firmado':c.estado.replace(/_/g,' ')}
      </span>
    </div>
    <dl className="mt-4 rounded-field border border-slateux-100 bg-slateux-50 px-4 py-3">
      <div><dt className="text-xs text-slateux-600">Fecha de firma</dt>
        <dd className="mt-1 text-sm font-semibold text-ink-800">{tieneFirma?<TextoFecha fecha={c.fechaFirma}/>:'Pendiente de firma'}</dd>
      </div>
    </dl>
    <div className="mt-4 flex items-start gap-2 rounded-field bg-slateux-50 p-3">
      {disponibles>0?
        <FileCheck2Icon className="mt-0.5 h-4 w-4 shrink-0 text-ink-700"/>:
        <FileLock2Icon className="mt-0.5 h-4 w-4 shrink-0 text-slateux-500"/>}
      <p className="text-xs leading-relaxed text-slateux-600">
        {disponibles===0?
          'Los documentos de este contrato aún no están disponibles en el portal.':
          `Documentos publicados: ${c.documentosPublicados}. Anexos publicados: ${c.anexosPublicados}.`}
      </p>
      {disponibles>0&&<Link to="/portal/documentos" className="ml-auto shrink-0 text-xs font-semibold text-ink-700 hover:underline">Ver documentos</Link>}
    </div>
  </li>;
}
export function MiLote() {
  const navigate=useNavigate();
  const [respuesta,setRespuesta]=useState<PortalLotesContratosResponse|null>(null);
  const [params,setParams]=useSearchParams();
  const [error,setError]=useState<string|null>(null);
  const [cargando,setCargando]=useState(true);
  const [version,setVersion]=useState(0);
  useEffect(()=>{
    const controller=new AbortController();
    setCargando(true);setError(null);
    void portalCoreGet<PortalLotesContratosResponse>(
      '/portal-cliente/lotes-contratos',controller.signal
    ).then(x=>{
      if(!controller.signal.aborted)setRespuesta(x);
    }).catch((e:unknown)=>{
      if(controller.signal.aborted)return;
      setRespuesta(null);
      if(e instanceof ApiError && e.status===401){
        navigate('/login',{replace:true});
        return;
      }
      setError(e instanceof Error?e.message:'No se pudo cargar su expediente.');
    }).finally(()=>{if(!controller.signal.aborted)setCargando(false);});
    const foco=()=>setVersion(v=>v+1);
    window.addEventListener('focus',foco);
    return()=>{controller.abort();window.removeEventListener('focus',foco)};
  },[navigate,version]);
  const operaciones=respuesta?.items??[];
  const solicitada=params.get('venta');
  const actual=seleccionarOperacion(operaciones,solicitada);
  const elegir=(id:number)=>{setParams(prev=>{const next=new URLSearchParams(prev);next.set('venta',String(id));return next;});};
  return <div className="space-y-6">
    <PageHeader eyebrow="Expediente inmobiliario"
      title="Mi lote y contratos"
      description="Detalles de las operaciones vinculadas"
    />
    {cargando&&<Card as="section" className="p-8">
      <p role="status" className="text-sm text-slateux-600">Consultando su expediente…</p>
    </Card>}
    {error&&<Card as="section" className="border-danger-200 p-6">
      <h2 className="text-sm font-semibold text-danger-700">No se pudo consultar su lote</h2>
      <p role="alert" className="mt-2 text-sm text-danger-700">{error}</p>
      <p className="mt-2 text-xs text-slateux-500">
        Por seguridad no se mostrarán datos de demostración ni expedientes ajenos.
      </p>
      <button type="button" onClick={()=>setVersion(v=>v+1)} className="mt-4 inline-flex items-center gap-2 rounded-field bg-ink-800 px-3 py-2 text-xs font-semibold text-white hover:bg-ink-700"><RefreshCwIcon className="h-4 w-4"/>Reintentar</button>
    </Card>}
    {!cargando&&!error&&respuesta&&operaciones.length===0&&
      <Card as="section" className="p-7">
        <h2 className="text-base font-semibold text-ink-800">Sin lotes vinculados</h2>
        <p className="mt-2 text-sm leading-relaxed text-slateux-600">
          No encontramos compras asociadas a su cuenta actual. Si ya realizó
          una compra, solicite a MONOLITHE verificar la asociación de su identidad.
        </p>
      </Card>
    }
    {!cargando&&!error&&operaciones.length>0&&<>
      {solicitada!==null&&!actual&&<Card as="section" className="p-4"><p role="alert" className="text-sm text-warn-700">La operación solicitada no está disponible en tu cuenta. Selecciona una de tus compras.</p><Link to="/portal/lote" className="mt-2 inline-block text-sm font-semibold text-ink-700 hover:underline">Ver mi primera operación</Link></Card>}
      {(operaciones.length>1||!actual)&&<div className="space-y-2">
        <p className="text-xs font-semibold text-ink-700">
          Selecciona tu lote
        </p>
        <div role="group" aria-label="Mis operaciones inmobiliarias"
          className="grid grid-cols-1 gap-2 sm:flex sm:flex-wrap">
          {operaciones.map(x=>{const seleccionada=x.idVenta===actual?.idVenta;return <button type="button" key={x.idVenta}
            aria-pressed={x.idVenta===actual?.idVenta}
            onClick={()=>elegir(x.idVenta)}
            className={`group inline-flex min-h-14 min-w-0 items-center gap-3 rounded-xl border px-4 py-2.5 text-left text-sm font-semibold transition-colors focus-visible:outline focus-visible:outline-2 focus-visible:outline-offset-2 focus-visible:outline-ink-700 sm:min-w-[180px] ${
              seleccionada?'border-ink-800 bg-ink-800 text-white shadow-sm':
              'border-slateux-200 bg-white text-ink-700 hover:border-brass-400 hover:bg-brass-50'}`}>
            <span className={`flex h-9 w-9 shrink-0 items-center justify-center rounded-lg ${seleccionada?'bg-white/10 text-brass-400':'bg-brass-50 text-brass-600'}`}><LandPlotIcon className="h-5 w-5"/></span>
            <span className="min-w-0 flex-1 break-words">{x.lote.manzana??x.lote.codigoManzana??'Manzana'} · Lote {x.lote.numero}</span>
            {seleccionada&&<CheckCircle2Icon className="h-4 w-4 shrink-0 text-brass-400"/>}
          </button>})}
        </div>
      </div>}
      {actual&&<>
      <Card as="section" className="p-5">
        <div className="flex flex-wrap items-start justify-between gap-3">
          <div>
            <p className="text-xs font-semibold uppercase tracking-wide text-slateux-500">
              Operación inmobiliaria
            </p>
            <h2 className="mt-1 text-lg font-semibold text-ink-800">{actual.codigoVenta}</h2>
            <p className="mt-1 text-xs text-slateux-600">
              Estado de venta: {actual.estadoVenta.replace(/_/g,' ')}
              {' · '}{actual.esTitular?'Titular registrado':'Participante de la compra'}
            </p>
          </div>
          <div className="text-left sm:text-right">
            <p className="text-xs text-slateux-500">Precio de venta pactado</p>
            <p className="text-lg font-semibold text-ink-800 tabular-nums">
              {formatCurrency(actual.precioVentaPactado)}
            </p>
          </div>
        </div>
      </Card>
      <div className="grid gap-5 lg:grid-cols-2">
        <FichaLote lote={actual.lote}/>
        <FichaProyecto proyecto={actual.proyecto}/>
      </div>
      <Card as="section">
        <CardHeader title="Situación contractual"
          description="Estados y Fechas del expediente"
          icon={<ClipboardListIcon className="h-5 w-5"/>}/>
        {actual.contratos.length===0?
          <p className="px-5 py-6 text-sm text-slateux-600">
            Esta operación todavía no tiene contratos registrados.
          </p>:
          <ul className="space-y-3 p-5">
            {actual.contratos.map(c=><Contrato key={c.idContrato} c={c}/>)}
          </ul>}
      </Card>
      <Card as="section" className="p-5">
        <div className="flex items-start gap-3">
          <RulerIcon className="mt-1 h-5 w-5 shrink-0 text-slateux-500"/>
          <div>
            <h3 className="text-sm font-semibold text-ink-800">
              Plano del lote
            </h3>
            <p className="mt-2 text-sm leading-relaxed text-slateux-600">
              La visualización interactiva del plano aún no está habilitada. Puedes consultar las dimensiones registradas en la ficha de tu lote.
            </p>
          </div>
        </div>
      </Card>
      </>}
    </>}
  </div>;
}
