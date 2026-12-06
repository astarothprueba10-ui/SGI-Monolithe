import {SimuladorPrepago} from '../financing/SimuladorPrepago';
import { useCallback } from 'react';
import { Card,CardHeader } from '../ui/Card';
import { Modal } from '../ui/Modal';
import { Alert } from '../ui/Feedback';
import { Button } from '../ui/Button';
import { Table,TH,TR,TD } from '../ui/Table';
import { StatusBadge } from '../ui/Badge';
import { prepagoBackend } from '../../services/prepagoBackend';
import { useConsultaPrepago } from '../../hooks/useConsultaPrepago';
import { importePrepago,type ResumenPrepago,type RegularizacionPrepago,type DiagnosticoPlan } from '../../types/prepago';

const motivos:Record<string,string>={DIFERENCIA_CRONOGRAMA:'Diferencia de cronograma',SIN_CUOTAS:'Sin cuotas',
  CONTRATO_SIN_SNAPSHOT:'Condiciones históricas sin snapshot',CUOTAS_PARCIALES:'Cuotas parciales',
  CUOTAS_EXIGIBLES:'Cuotas exigibles',CUOTAS_ADELANTADAS:'Cuotas adelantadas',PAGOS_SIN_IMPUTAR:'Pagos sin imputar',
  INICIAL_POR_CONCILIAR:'Inicial por conciliar',RECONSTRUCCION_MULTIVERSION_PENDIENTE:'Reconstrucción multiversión pendiente'};
function Resumen({r}:{r:ResumenPrepago}) {
  const valores=[['Capital contractual',r.capitalContractual],['Capital de apertura',r.capitalApertura],
    ['Capital pendiente',r.capitalPendiente],['Saldo exigible',r.saldoExigible],['Capital extraordinario',r.capitalExtraordinarioConfirmado],
    ['Interés devengado confirmado',r.interesDevengadoConfirmado],['Ahorro acumulado',r.ahorroIntereses],
    ['Pagos sin imputar',r.pagosConfirmadosSinAplicar],['Inicial por conciliar',r.inicialPorConciliar]] as const;
  return <div className="grid gap-3 sm:grid-cols-3">{valores.map(([label,valor])=><Card key={label} className="p-3">
    <p className="text-xs text-brand-500">{label}</p><p className="mt-1 text-lg font-bold tabular-nums text-brand-900">{importePrepago(valor)}</p>
  </Card>)}</div>;
}
function Versiones({r}:{r:ResumenPrepago}) {
  return <Card><CardHeader title="Versiones de cronograma" description="Importes históricos y capital de apertura. No son nuevos cobros."/>
    <Table head={<><TH>Versión</TH><TH>Estado</TH><TH align="right">Capital apertura</TH><TH align="right">Interés plan</TH><TH align="right">Total plan</TH></>}>
      {r.versiones.map(v=><TR key={v.idPlan}><TD>V{v.version}</TD><TD><StatusBadge status={v.estado}/>{v.vigente&&<span className="ml-2 text-xs">Vigente</span>}</TD>
        <TD align="right">{importePrepago(v.capitalApertura)}</TD><TD align="right">{importePrepago(v.interesPlan)}</TD><TD align="right">{importePrepago(v.totalPlan)}</TD></TR>)}
    </Table></Card>;
}
function Cuotas({r}:{r:ResumenPrepago}) {
  return <Card><CardHeader title="Cuotas del plan vigente" description="Saldo exigible separado del abono confirmado."/>
    <Table head={<><TH>Cuota</TH><TH>Vencimiento</TH><TH>Estado</TH><TH align="right">Importe</TH><TH align="right">Abonado</TH><TH align="right">Exigible</TH></>}>
      {r.cuotas.map(c=><TR key={c.idCuota}><TD>{c.numero}</TD><TD>{c.vencimiento}</TD><TD>{c.estadoRegistrado}</TD>
      <TD align="right">{importePrepago(c.importe)}</TD><TD align="right">{importePrepago(c.abonadoConfirmado)}</TD>
      <TD align="right">{importePrepago(c.saldoExigible)}</TD></TR>)}</Table></Card>;
}
function Regularizacion({r}:{r:RegularizacionPrepago}) {
  return <Card className="p-4"><h3 className="text-sm font-semibold text-brand-900">Regularización contractual y financiera</h3>
    <div className="mt-3 grid gap-2 text-sm sm:grid-cols-3">
      <span>Diferencia capital: {importePrepago(r.diferenciaCapital)}</span><span>Diferencia interés: {importePrepago(r.diferenciaInteres)}</span>
      <span>Diferencia total: {importePrepago(r.diferenciaTotal)}</span></div>
    <div className="mt-3 flex flex-wrap gap-2">{r.motivos.length?r.motivos.map(m=><StatusBadge key={m} status={motivos[m]??m}
      className="bg-amber-50 text-amber-800 border-amber-200"/>):<span className="text-sm text-brand-500">Sin observaciones detectadas; no equivale a elegibilidad.</span>}</div>
  </Card>;
}
export function DetallePrepago({plan,onClose}:{plan:DiagnosticoPlan;onClose:()=>void}) {
  const consultar=useCallback((signal:AbortSignal)=>Promise.all([prepagoBackend.resumen(plan.id_venta,signal),
    prepagoBackend.regularizacion(plan.id_venta,signal)]),[plan.id_venta]);
  const {datos,error,cargando}=useConsultaPrepago(consultar,0);
  return <Modal open onClose={onClose} width="max-w-5xl" title={'Diagnóstico · '+plan.codigo_venta}
    description="Importes expresados en la moneda del contrato. Lectura no vinculante." footer={<Button onClick={onClose}>Cerrar</Button>}>
    <div className="space-y-4">{cargando&&<p role="status" className="text-sm text-brand-500">Consultando financiamiento…</p>}
      {error&&<Alert tone="danger" title="No se pudo consultar">{error}</Alert>}
      <SimuladorPrepago idVenta={plan.id_venta}/>
      {datos&&<><Regularizacion r={datos[1]}/><Resumen r={datos[0]}/><Versiones r={datos[0]}/><Cuotas r={datos[0]}/></>}
    </div></Modal>;
}
