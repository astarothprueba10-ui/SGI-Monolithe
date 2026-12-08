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
import { importePrepago,type ResumenPrepago,type DiagnosticoPlan } from '../../types/prepago';

function Resumen({r}:{r:ResumenPrepago}) {
  const valores=[['Capital contractual',r.capitalContractual],['Capital de apertura',r.capitalApertura],
    ['Capital pendiente',r.capitalPendiente],['Saldo exigible',r.saldoExigible],['Capital extraordinario',r.capitalExtraordinarioConfirmado],
    ...(r.interesDevengadoConfirmado>0?[['Interés generado confirmado',r.interesDevengadoConfirmado] as const]:[]),['Ahorro acumulado',r.ahorroIntereses],
    ['Pagos sin imputar',r.pagosConfirmadosSinAplicar],['Inicial por conciliar',r.inicialPorConciliar]] as const;
  return <div className="grid gap-3 sm:grid-cols-3">{valores.map(([label,valor])=><Card key={label} className="p-3">
    <p className="text-xs text-brand-500">{label}</p><p className="mt-1 text-lg font-bold tabular-nums text-brand-900">{importePrepago(valor)}</p>
  </Card>)}</div>;
}
function Versiones({r}:{r:ResumenPrepago}) {
  return <Card><CardHeader title="Historial de cronogramas" description="Importes históricos y capital de apertura. No son nuevos cobros."/>
    <Table head={<><TH>Cronograma</TH><TH>Estado</TH><TH align="right">Capital apertura</TH><TH align="right">Interés plan</TH><TH align="right">Total plan</TH></>}>
      {r.versiones.map(v=><TR key={v.idPlan}><TD>{v.version===1?'Inicial':'Actualizado'}</TD><TD><StatusBadge status={v.estado}/>{v.vigente&&<span className="ml-2 text-xs">Vigente</span>}</TD>
        <TD align="right">{importePrepago(v.capitalApertura)}</TD><TD align="right">{importePrepago(v.interesPlan)}</TD><TD align="right">{importePrepago(v.totalPlan)}</TD></TR>)}
    </Table></Card>;
}
function Cuotas({r}:{r:ResumenPrepago}) {
  const cierre=r.cierreLiquidacion;
  if(cierre)return <Card><CardHeader title="Cronograma liquidado" description={`${cierre.cuotasPagadas} de ${cierre.cantidadCuotas} cuotas pagadas · ${cierre.cuotasLiquidadas} liquidadas. Liquidación única: S/ ${importePrepago(cierre.liquidacionConfirmada)}`}/><Table head={<><TH>Cuota</TH><TH>Vencimiento</TH><TH>Estado</TH><TH align="right">Capital</TH><TH align="right">Interés</TH><TH align="right">Importe</TH><TH align="right">Abonado</TH><TH align="right">Exigible</TH></>}>
    {cierre.cuotas.map(c=><TR key={c.idCuota}><TD>{c.numero}</TD><TD>{c.fechaVencimiento}</TD><TD>{c.estadoCalculado==='LIQUIDADA'?'Liquidada':'Pagada'}</TD><TD align="right">{importePrepago(c.capital)}</TD><TD align="right">{importePrepago(c.interes)}</TD><TD align="right">{importePrepago(c.montoCuota)}</TD><TD align="right">{importePrepago(c.abonadoConfirmado)}</TD><TD align="right">{importePrepago(c.saldoCuota)}</TD></TR>)}</Table></Card>;
  return <Card><CardHeader title="Cuotas del plan vigente" description="Saldo exigible separado del abono confirmado."/>
    <Table head={<><TH>Cuota</TH><TH>Vencimiento</TH><TH>Estado</TH><TH align="right">Importe</TH><TH align="right">Abonado</TH><TH align="right">Exigible</TH></>}>
      {r.cuotas.map(c=><TR key={c.idCuota}><TD>{c.numero}</TD><TD>{c.vencimiento}</TD><TD>{c.estadoRegistrado}</TD>
      <TD align="right">{importePrepago(c.importe)}</TD><TD align="right">{importePrepago(c.abonadoConfirmado)}</TD>
      <TD align="right">{importePrepago(c.saldoExigible)}</TD></TR>)}</Table></Card>;
}
export function DetallePrepago({plan,onClose}:{plan:DiagnosticoPlan;onClose:()=>void}) {
  const consultar=useCallback((signal:AbortSignal)=>prepagoBackend.resumen(plan.id_venta,signal),[plan.id_venta]);
  const {datos,error,cargando}=useConsultaPrepago(consultar,0);
  return <Modal open onClose={onClose} width="max-w-5xl" title={'Diagnóstico · '+plan.codigo_venta}
    description="Importes expresados en la moneda del contrato. Lectura no vinculante." footer={<Button onClick={onClose}>Cerrar</Button>}>
    <div className="space-y-4">{cargando&&<p role="status" className="text-sm text-brand-500">Consultando financiamiento…</p>}
      {error&&<Alert tone="danger" title="No se pudo consultar">{error}</Alert>}
      {datos&&<>{!datos.cierreLiquidacion&&<SimuladorPrepago idVenta={plan.id_venta} resumen={datos} sinCondiciones={!plan.tiene_snapshot}/>}<Resumen r={datos}/><Versiones r={datos}/><Cuotas r={datos}/></>}
    </div></Modal>;
}
