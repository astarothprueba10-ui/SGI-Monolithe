import {HistorialVersionesPortal} from '../../components/portal/HistorialVersionesPortal';
import { useEffect, useMemo, useState } from 'react';
import {Link, useNavigate,useSearchParams } from 'react-router-dom';
import {
  CalendarClockIcon, CheckCircle2Icon, RefreshCwIcon,
  SearchIcon, WalletIcon, LandPlotIcon, CoinsIcon, CircleAlertIcon, ReceiptTextIcon
} from 'lucide-react';
import { PageHeader } from '../../components/portal/PageHeader';
import { Card, CardHeader } from '../../components/ui/Card';
import { portalCoreGet } from '../../lib/portalCoreApi';
import { ApiError } from '../../lib/apiClient';
import type {
  EstadoCuotaReal, PortalCronogramaResponse, PortalCuotaReal,
  PortalMovimientoConfirmado, PortalCronogramaOperacion
} from '../../types/portal-cronograma';
import { formatCurrency, formatDate } from '../../utils/format';

import {coincideCuota, resumenPago, inicialConciliada, resumenCuotasConsolidado} from '../../utils/cronogramaReal';
import type {FiltroCronograma as Filtro} from '../../utils/cronogramaReal';
const filtros: { valor: Filtro; texto: string }[] = [
  { valor: 'TODAS', texto: 'Todas' },
  { valor: 'PENDIENTE', texto: 'Pendientes' },
  { valor: 'EN_REVISION', texto: 'En revisión' },
  { valor: 'PAGADA', texto: 'Pagadas' },
  { valor: 'LIQUIDADA', texto: 'Liquidadas' },
  { valor: 'ATRASADAS', texto: 'Atrasadas' },
  { valor: 'VENCIDA', texto: 'Vencidas' },
  { valor: 'PROXIMAS', texto: 'Próximas a vencer' },
  { valor: 'INICIAL', texto: 'Inicial' }
];
const tonos: Record<EstadoCuotaReal, string> = {
  PENDIENTE: 'bg-slateux-100 text-slateux-700',
  PARCIAL: 'bg-warn-50 text-warn-700',
  VENCIDA: 'bg-danger-50 text-danger-700',
  PAGADA: 'bg-success-50 text-success-700',
  ANULADA: 'bg-slateux-100 text-slateux-500',
  SUSTITUIDA: 'bg-slateux-100 text-slateux-600',
  LIQUIDADA: 'bg-sky-50 text-sky-700'
};

function Indicador({ titulo, valor, detalle, tono='dorado', Icon=WalletIcon }: {
  titulo: string; valor: string; detalle?: string; tono?: 'dorado'|'verde'|'alerta'; Icon?: typeof WalletIcon;
}) {
  const color=tono==='verde'?'bg-success-50 text-success-700':tono==='alerta'?'bg-danger-50 text-danger-700':'bg-brass-50 text-brass-600';
  return <Card className="flex min-w-0 items-start gap-3 p-4">
    <span className={'flex h-10 w-10 shrink-0 items-center justify-center rounded-xl '+color}><Icon className="h-5 w-5"/></span>
    <div className="min-w-0"><p className="text-xs font-medium text-slateux-600">{titulo}</p>
    <p className={'mt-1 break-words text-lg font-bold tabular-nums '+(tono==='verde'?'text-success-700':'text-ink-800')}>{valor}</p>
    {detalle && <p className="mt-1 text-xs leading-relaxed text-slateux-500">{detalle}</p>}</div>
  </Card>;
}
function EstadoPago({operacion}:{operacion:PortalCronogramaOperacion}) {
  const pago=resumenPago(operacion);
  if(!pago)return null;
  return <Card as="section" className="p-5">
    <div className="grid gap-3 sm:grid-cols-3">
      <Indicador titulo="Monto a pagar" valor={formatCurrency(pago.total)} Icon={ReceiptTextIcon}/>
      <Indicador titulo="Monto conciliado" valor={formatCurrency(pago.conciliado)} tono={pago.conciliado>0?'verde':'dorado'} Icon={CheckCircle2Icon}/>
      <Indicador titulo="Saldo" valor={formatCurrency(pago.saldo)} tono={pago.liquidado?'verde':'dorado'}/>
    </div>
    {pago.liquidado?<div className="mt-4 flex min-h-32 flex-col items-center justify-center gap-2 rounded-xl border border-success-200 bg-success-50 p-5 text-center text-success-700"><CheckCircle2Icon className="h-14 w-14"/><h2 className="text-xl font-bold">Pago sin Saldo Pendiente</h2><p className="text-sm">{operacion.modalidad==='CONTADO'?'Compra al contado acreditada':'Financiamiento liquidado'}</p></div>
      :operacion.modalidad==='CONTADO'?<div className="mt-4 flex items-start gap-3 rounded-xl border border-warn-200 bg-warn-50 p-4 text-warn-700"><CircleAlertIcon className="h-5 w-5 shrink-0"/><div><h2 className="font-semibold">Compra al contado · Pago pendiente de validación</h2><p className="mt-1 text-xs">No requiere cronograma de cuotas. El saldo refleja el importe por acreditar, no una mora automática.</p></div></div>
      :operacion.estadoPlan==='COMPLETADO'?<p role="status" className="mt-3 text-sm text-warn-700">El plan figura completado, pero la acreditación de todos los importes aún no se ha verificado.</p>:null}
  </Card>;
}

function Estado({ cuota }: { cuota: PortalCuotaReal }) {
  if(cuota.enRevision) return <div className="flex flex-col items-start gap-1"><span className="inline-flex rounded-full bg-warn-50 px-2.5 py-1 text-xs font-semibold text-warn-700">En revisión</span><span className="text-xs text-slateux-600">Comprobante recibido · pendiente de validación</span>{cuota.cuotaAtrasada&&!cuota.revisionATiempo&&<span className="text-xs text-danger-700">Saldo pendiente fuera de plazo</span>}</div>;
  const label = cuota.estadoCalculado.replace(/_/g, ' ').toLowerCase();
  return <div className="flex flex-col items-start gap-1">
    <span className={'inline-flex rounded-full px-2.5 py-1 text-xs font-semibold ' + tonos[cuota.estadoCalculado]}>
      {label.charAt(0).toUpperCase() + label.slice(1)}
    </span>
    {cuota.cuotaAtrasada && <span className="text-xs font-medium text-danger-700">
      Atrasada {cuota.diasMora} {cuota.diasMora === 1 ? 'día' : 'días'}
    </span>}
    {cuota.proxima7Dias && <span className="text-xs text-warn-700">Vence en los próximos 7 días</span>}

  </div>;
}

function Movimientos({ items, codigoLiquidacion }: { items: PortalMovimientoConfirmado[]; codigoLiquidacion?:string }) {
  return <Card as="section">
    <CardHeader title="Aplicaciones de pagos confirmados"
      description="Solo los importes aplicados reducen saldos; no se muestran vouchers pendientes."
      icon={<CheckCircle2Icon className="h-[18px] w-[18px]" />} />
    {items.length === 0
      ? <p className="p-5 text-sm text-slateux-600">Todavía no se registran pagos confirmados y aplicados a este plan.</p>
      : <div className="overflow-x-auto">
        <table className="w-full min-w-[620px] text-left text-sm">
          <thead className="border-b border-slateux-200 bg-slateux-50 text-xs text-slateux-500">
            <tr>
              <th className="px-5 py-3 font-semibold">Pago</th>
              <th className="px-5 py-3 font-semibold">Aplicación</th>
              <th className="px-5 py-3 font-semibold">Fecha</th>
              <th className="px-5 py-3 text-right font-semibold">Importe aplicado</th>
            </tr>
          </thead>
          <tbody className="divide-y divide-slateux-100">
            {items.map(m => <tr key={m.idAplicacion}>
              <td className="px-5 py-3 font-medium text-ink-800">{m.codigoPago ?? 'Pago registrado'}</td>
              <td className="px-5 py-3 text-slateux-600">
                {m.tipo === 'INICIAL' ? 'Inicial adicional' : m.tipo==='AMORTIZACION_CAPITAL'?(m.codigoPago===codigoLiquidacion?'Liquidación anticipada':'Amortización de capital'):m.tipo==='INTERES_DEVENGADO'?'Interés devengado':'Cuota ' + String(m.numeroCuota ?? '—')}
              </td>
              <td className="px-5 py-3 text-slateux-600">
                {m.fechaAplicacion ? formatDate(m.fechaAplicacion) : 'No registrada'}
              </td>
              <td className="px-5 py-3 text-right font-semibold tabular-nums text-ink-800">
                {formatCurrency(m.montoAplicado)}
              </td>
            </tr>)}
          </tbody>
        </table>
      </div>}
  </Card>;
}

export function Cronograma() {
  const navigate = useNavigate();
  const [datos, setDatos] = useState<PortalCronogramaResponse | null>(null);
  const [params,setParams]=useSearchParams();
  const elegida=params.get('venta');
  const [cargando, setCargando] = useState(true);
  const [error, setError] = useState<string | null>(null);
  const [version, setVersion] = useState(0);
  const [filtro, setFiltro] = useState<Filtro>('TODAS');
  const [busqueda, setBusqueda] = useState('');

  useEffect(() => {
    const controller = new AbortController();
    let ocupado=false;
    const consultar=async(inicial=false)=>{
      if(ocupado||controller.signal.aborted)return;
      ocupado=true;
      if(inicial)setCargando(true);
      try {
        const r=await portalCoreGet<PortalCronogramaResponse>('/portal-cliente/cronograma',controller.signal);
        if(!controller.signal.aborted){setDatos(r);setError(null);}
      } catch(e:unknown){
        if(controller.signal.aborted)return;
        if(e instanceof ApiError && e.status===401){setDatos(null);navigate('/login',{replace:true});return;}
        if(e instanceof ApiError && e.status===403)setDatos(null);
        setError(e instanceof Error?e.message:'No se pudo consultar el cronograma.');
      } finally {ocupado=false;if(!controller.signal.aborted)setCargando(false);}
    };
    void consultar(true);
    const actualizar=()=>{if(document.visibilityState==='visible')void consultar()};
    const timer=window.setInterval(actualizar,30000);
    document.addEventListener('visibilitychange',actualizar);
    return()=>{controller.abort();window.clearInterval(timer);document.removeEventListener('visibilitychange',actualizar)};
  }, [navigate, version]);

  const operaciones = datos?.items ?? [];
  const actual = elegida===null?operaciones[0]??null:operaciones.find(o => String(o.idVenta)===elegida)??null;
  const consolidado=actual?resumenCuotasConsolidado(actual):null;
  const cierre=consolidado?.cierre;
  const cuotas = consolidado?.cuotas ?? [];
  const visibles = useMemo(() => cuotas.filter(c => coincideCuota(c,filtro,busqueda)),[cuotas,filtro,busqueda]);
  const plan = actual?.financiamiento;
  const proxima=cuotas.filter(c=>c.saldoCuota>0&&!c.enRevision&&c.estadoCalculado!=='ANULADA'&&c.estadoCalculado!=='SUSTITUIDA'&&!c.cuotaAtrasada).sort((a,b)=>a.fechaVencimiento.localeCompare(b.fechaVencimiento)||a.numero-b.numero)[0];
  const inicial=plan?inicialConciliada(plan):0;
  const mostrarInicial=Boolean(plan&&plan.inicialAdicionalPactada>0&&(filtro==='INICIAL'||filtro==='TODAS')&&(!busqueda.trim()||'inicial'.includes(busqueda.trim().toLowerCase())));
  const liquidado=actual?resumenPago(actual)?.liquidado===true:false;
  return <div className="space-y-6">
    <PageHeader eyebrow="Mi financiamiento" title="Cronograma, cuotas y saldos"
      description="Información contractual y aplicaciones confirmadas." />
    {cargando && !datos && <Card as="section" className="p-7">
      <p role="status" className="text-sm text-slateux-600">Consultando sus cuotas y aplicaciones confirmadas…</p>
    </Card>}
    {error && <Card as="section" className="border-danger-200 p-6">
      <h2 className="font-semibold text-danger-700">No se pudo cargar el cronograma</h2>
      <p role="alert" className="mt-2 text-sm text-danger-700">{error}</p>
      <button type="button" onClick={()=>setVersion(v=>v+1)} className="mt-3 inline-flex items-center gap-2 rounded-field bg-ink-800 px-3 py-2 text-xs font-semibold text-white"><RefreshCwIcon className="h-4 w-4"/>Reintentar</button>
    </Card>}

    {!cargando && !error && datos && operaciones.length === 0 &&
      <Card as="section" className="p-7">
        <h2 className="font-semibold text-ink-800">Sin compras vinculadas a esta cuenta</h2>
        <p className="mt-2 text-sm text-slateux-600">
          No existe un expediente de compra asociado a su identidad. Comuníquese con la inmobiliaria si ya formalizó una operación.
        </p>
      </Card>}

    {!error&&datos&&operaciones.length>0&&!actual&&<Card className="p-4"><p role="alert" className="text-sm text-warn-700">La operación solicitada no está disponible en tu cuenta.</p><button type="button" onClick={()=>setParams({})} className="mt-2 text-sm font-semibold underline">Ver mis compras</button></Card>}
    {!error && actual && <>
      {operaciones.length>1&&<div className="space-y-2">
        <p className="text-xs font-semibold text-ink-700">Selecciona tu lote</p>
        <div role="group" aria-label="Mis operaciones inmobiliarias" className="grid grid-cols-1 gap-2 sm:flex sm:flex-wrap">
          {operaciones.map(o=>{const seleccionado=o.idVenta===actual.idVenta;return <button type="button" key={o.idVenta} aria-pressed={seleccionado}
            onClick={()=>{setParams({venta:String(o.idVenta)});setFiltro('TODAS');setBusqueda('')}}
            className={'inline-flex min-h-14 min-w-0 items-center gap-3 rounded-xl border px-4 py-2.5 text-left text-sm font-semibold transition-colors focus-visible:ring-2 focus-visible:ring-brass-400 sm:min-w-[180px] '+(seleccionado?'border-ink-800 bg-ink-800 text-white shadow-sm':'border-slateux-200 bg-white text-ink-700 hover:border-brass-400 hover:bg-brass-50')}>
            <span className={'flex h-9 w-9 shrink-0 items-center justify-center rounded-lg '+(seleccionado?'bg-white/10 text-brass-400':'bg-brass-50 text-brass-600')}><LandPlotIcon className="h-5 w-5"/></span>
            <span className="min-w-0 flex-1 break-words">{o.manzana??'Manzana sin registrar'} · Lote {o.numeroLote}</span>
            {seleccionado&&<CheckCircle2Icon className="h-4 w-4 shrink-0 text-brass-400"/>}
          </button>})}
        </div>
      </div>}
      <Card as="section" className="p-4 sm:p-5">
        <h2 className="text-base font-semibold text-ink-800">{actual.proyecto}</h2>
        <p className="mt-1 text-sm text-slateux-600">{actual.codigoVenta} · {actual.manzana??'Manzana sin registrar'} · Lote {actual.numeroLote}</p>
      </Card>
      {actual.estadoVenta==='ANULADA'?<Card className="p-5"><p className="font-semibold text-slateux-600">Operación anulada</p></Card>:<>
      {(actual.modalidad==='CONTADO'||liquidado||actual.estadoPlan==='COMPLETADO')&&<EstadoPago operacion={actual}/>}
      {plan?.prepago&&<HistorialVersionesPortal r={plan.prepago}/>}
      {actual.modalidad==='CONTADO'?null:!plan ? <Card as="section" className="p-6">
        <div className="flex items-center gap-2 text-warn-700">
          <CalendarClockIcon className="h-5 w-5" />
          <h2 className="font-semibold">Sin cronograma exigible disponible</h2>
        </div>
        <p className="mt-2 text-sm leading-relaxed text-slateux-600">
          Esta operación no tiene un plan activo con contrato firmado y vigente.
          No se mostrarán proyecciones como cuotas pendientes ni saldos exigibles.
        </p>
      </Card> : <>
        <div className="grid grid-cols-1 gap-3 sm:grid-cols-2 lg:grid-cols-3">
          <Indicador titulo={cierre?'Total definitivo del financiamiento':plan.prepago?'Total del cronograma actual':'Total de cuotas pactado'} valor={formatCurrency(cierre?.totalFinanciamiento??plan.totalCuotasPactado)} detalle={cierre?'Sin incluir la inicial ni reserva':plan.numeroCuotas+' cuotas de este plan'} Icon={ReceiptTextIcon}/>
          <Indicador titulo="Aplicado a cuotas" valor={formatCurrency(consolidado?.aplicado??0)} detalle="Pagos ordinarios confirmados de todo el financiamiento" tono={(consolidado?.aplicado??0)>0?'verde':'dorado'} Icon={CheckCircle2Icon}/>
          <Indicador titulo="Saldo de cuotas" valor={formatCurrency(plan.prepago?.saldoExigible??plan.saldoCuotas)} detalle="Importe pendiente del financiamiento" tono={plan.saldoCuotas===0?'verde':'dorado'}/>
          <Indicador titulo="Inicial Conciliada" valor={formatCurrency(inicial)} detalle="Importe inicial para financiamiento" tono={inicial>0?'verde':'dorado'} Icon={CoinsIcon}/>
          <Indicador titulo="Cuotas pagadas" valor={(consolidado?.pagadas??0)+' de '+(consolidado?.cantidad??0)} detalle={cierre?cierre.cuotasLiquidadas+' cuotas liquidadas':undefined} tono={(consolidado?.pagadas??0)>0?'verde':'dorado'} Icon={CheckCircle2Icon}/>
          <Indicador titulo="Reserva acreditada" valor={actual.reservaConfirmada==null?'Por verificar':formatCurrency(actual.reservaConfirmada)} detalle="Reserva aplicada al precio de venta" tono={(actual.reservaConfirmada??0)>0?'verde':'dorado'} Icon={CoinsIcon}/>
          {cierre?<>
            <Indicador titulo="Amortización anticipada" valor={formatCurrency(cierre.amortizacionConfirmada)} detalle="Abonos extraordinarios anteriores" tono="verde" Icon={CoinsIcon}/>
            <Indicador titulo="Liquidación anticipada" valor={formatCurrency(cierre.liquidacionConfirmada)} detalle="Capital extinguido en un único pago" tono="verde" Icon={CheckCircle2Icon}/>
            <Indicador titulo="Ahorro total en intereses" valor={formatCurrency(cierre.ahorroIntereses)} detalle="Intereses que no se cobraron" tono="verde" Icon={CoinsIcon}/>
          </>:<>
          <Indicador titulo="Cuotas en revisión" valor={String(cuotas.filter(c=>c.enRevision).length)} detalle="Comprobantes recibidos por Finanzas" Icon={ReceiptTextIcon}/>
          <Indicador titulo="Cuotas atrasadas" valor={String(actual.resumenEstados.atrasadas)} detalle={formatCurrency(actual.resumenEstados.montoAtrasado)+' con atraso'} tono={actual.resumenEstados.atrasadas>0?'alerta':'verde'} Icon={CircleAlertIcon}/>
          <Indicador titulo={proxima?.proxima7Dias?'Cuota a punto de vencer':'Próxima cuota'} valor={proxima?'Cuota '+proxima.numero:'Sin próximas cuotas'} detalle={proxima?'Vence el '+formatDate(proxima.fechaVencimiento)+' · '+formatCurrency(proxima.saldoCuota):undefined} Icon={CalendarClockIcon}/>
          </>}
        </div>
        <Card as="section">
          <CardHeader title="Detalle del cronograma" icon={<CalendarClockIcon className="h-[18px] w-[18px]" />}
            description={filtro==='INICIAL'?'Inicial del financiamiento':String(visibles.length)+' de '+String(cuotas.length)+' cuotas'} />
          {cierre&&<p className="px-5 py-3 text-xs text-slateux-600">Las cuotas liquidadas tienen interés y saldo cero. El capital se extinguió mediante la liquidación anticipada de {formatCurrency(cierre.liquidacionConfirmada)}, no mediante pagos individuales de cuotas. Los intereses originales se conservan en el historial.</p>}
          <div className="flex flex-wrap items-center gap-2 border-b border-slateux-200 px-5 py-4">
            <div role="group" aria-label="Filtrar cuotas por estado" className="flex flex-wrap gap-1.5">
              {filtros.filter(f=>f.valor!=='LIQUIDADA'||!!cierre).map(f => <button key={f.valor} type="button" aria-pressed={filtro === f.valor}
                onClick={() => setFiltro(f.valor)}
                className={'rounded-full border px-3 py-1.5 text-xs font-semibold ' +
                  (filtro === f.valor ? 'border-ink-800 bg-ink-800 text-white' : 'border-slateux-200 text-slateux-600')}>
                {f.texto}
              </button>)}
            </div>
            <div className="relative ml-auto w-full sm:w-60">
              <SearchIcon className="pointer-events-none absolute left-3 top-2.5 h-4 w-4 text-slateux-400" />
              <input type="search" value={busqueda} onChange={e => setBusqueda(e.target.value)}
                placeholder="Buscar cuota o fecha" aria-label="Buscar cuota o fecha"
                className="w-full rounded-field border border-slateux-200 py-2 pl-9 pr-3 text-sm text-ink-800" />
            </div>
          </div>
          {visibles.length === 0 && !mostrarInicial
            ? <p className="p-6 text-sm text-slateux-600">No hay cuotas para el filtro seleccionado.</p>
            : <div className="overflow-x-auto">
              <table className="w-full min-w-[830px] text-left text-sm">
                <caption className="sr-only">Cuotas con capital, intereses, abonos, saldo y vencimiento</caption>
                <thead className="border-b border-slateux-200 bg-slateux-50 text-xs text-slateux-500">
                  <tr>
                    <th className="px-4 py-3 font-semibold">Cuota</th>
                    <th className="px-4 py-3 font-semibold">Vencimiento</th>
                    <th className="px-4 py-3 text-right font-semibold">Capital</th>
                    <th className="px-4 py-3 text-right font-semibold">Interés</th>
                    <th className="px-4 py-3 text-right font-semibold">Monto</th>
                    <th className="px-4 py-3 text-right font-semibold">Abonado</th>
                    <th className="px-4 py-3 text-right font-semibold">Saldo</th>
                    <th className="px-4 py-3 font-semibold">Estado</th>
                  </tr>
                </thead>
                <tbody className="divide-y divide-slateux-100">
                  {mostrarInicial&&<tr className="bg-brass-50/50">
                    <td className="px-4 py-3 font-semibold text-ink-800">Inicial</td>
                    <td className="px-4 py-3 text-slateux-600">—</td>
                    <td className="px-4 py-3 text-right">—</td><td className="px-4 py-3 text-right">—</td>
                    <td className="px-4 py-3 text-right tabular-nums">{formatCurrency(plan.inicialAdicionalPactada)}</td>
                    <td className="px-4 py-3 text-right tabular-nums">{formatCurrency(inicial)}</td>
                    <td className="px-4 py-3 text-right font-semibold tabular-nums">{formatCurrency(plan.saldoInicial)}</td>
                    <td className="px-4 py-3"><span className={'rounded-full px-2.5 py-1 text-xs font-semibold '+(plan.saldoInicial===0?'bg-success-50 text-success-700':'bg-warn-50 text-warn-700')}>{plan.saldoInicial===0?'Conciliada':'Por conciliar'}</span></td>
                  </tr>}
                  {visibles.map(c => <tr key={c.idCuota} className="hover:bg-slateux-50">
                    <td className="px-4 py-3 font-semibold text-ink-800">{c.numero}</td>
                    <td className="px-4 py-3 text-slateux-600">{formatDate(c.fechaVencimiento)}</td>
                    <td className="px-4 py-3 text-right tabular-nums">{formatCurrency(c.capital)}</td>
                    <td className="px-4 py-3 text-right tabular-nums">{formatCurrency(c.interes)}</td>
                    <td className="px-4 py-3 text-right tabular-nums">{formatCurrency(c.montoCuota)}</td>
                    <td className="px-4 py-3 text-right tabular-nums">{formatCurrency(c.abonadoConfirmado)}</td>
                    <td className="px-4 py-3 text-right font-semibold tabular-nums">{formatCurrency(c.saldoCuota)}</td>
                    <td className="px-4 py-3"><Estado cuota={c} /></td>
                  </tr>)}
                </tbody>
              </table>
            </div>}
        </Card>
        {cierre?.trazabilidadCompleta&&<Card as="section" className="p-5">
          <h3 className="text-sm font-semibold text-ink-800">Conciliación del financiamiento</h3>
          <p className="mt-1 text-xs text-slateux-600">Las cuotas liquidadas están cubiertas por un único pago. Este desglose suma ingresos reales, no vuelve a sumar las cuotas liquidadas.</p>
          <div className="mt-3 space-y-2 text-sm">
            <div className="flex justify-between gap-2"><span>Pagos ordinarios a cuotas ({cierre.cuotasPagadas})</span><strong>{formatCurrency(cierre.aplicadoCuotas)}</strong></div>
            {cierre.operacionesExtraordinarias?.map(op=><div key={op.codigoPago} className="flex justify-between gap-2 border-t border-slateux-100 pt-2"><span>{op.modalidad==='REDUCIR_CUOTA'?'Amortización · reducir cuota':op.modalidad==='REDUCIR_PLAZO'?'Amortización · reducir plazo':'Liquidación anticipada'}<span className="block text-xs text-slateux-500">{op.codigoPago} · {formatDate(op.fecha)}</span></span><strong>{formatCurrency(op.importe)}</strong></div>)}
            <div className="flex justify-between gap-2 border-t border-slateux-200 pt-2 font-semibold"><span>Total definitivo del financiamiento</span><span>{formatCurrency(cierre.totalFinanciamiento)}</span></div>
            {cierre.totalPropiedad!=null&&<div className="flex justify-between gap-2 text-success-700 font-semibold"><span>Total pagado por la propiedad (incluye inicial y reserva)</span><span>{formatCurrency(cierre.totalPropiedad)}</span></div>}
          </div>
        </Card>}
        <Movimientos codigoLiquidacion={cierre?.codigoPagoLiquidacion} items={filtro==='INICIAL'?actual.movimientosConfirmados.filter(m=>m.tipo==='INICIAL'):actual.movimientosConfirmados} />
        {!liquidado&&!cierre&&<Link to={'/portal/pagos?venta='+actual.idVenta} className="inline-flex rounded-field bg-ink-800 px-4 py-2 text-sm font-semibold text-white">Registrar un pago</Link>}
      </>}
      </>}
    </>}
  </div>;
}
