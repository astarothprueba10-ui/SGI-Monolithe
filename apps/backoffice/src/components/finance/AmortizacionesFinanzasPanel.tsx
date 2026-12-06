import {HistorialAtencionesPrepago} from './HistorialAtencionesPrepago';
import { useState } from 'react';
import { Clock,Inbox,MessageSquare,RefreshCw,ClipboardCheck } from 'lucide-react';
import { useAuth } from '../../contexts/AuthContext';
import { Card,CardHeader } from '../ui/Card';
import { Button } from '../ui/Button';
import { Alert,EmptyState } from '../ui/Feedback';
import { SearchInput,Select } from '../ui/Field';
import { StatusBadge } from '../ui/Badge';
import { Table,TH,TR,TD } from '../ui/Table';
import { prepagoBackend } from '../../services/prepagoBackend';
import { useConsultaPrepago } from '../../hooks/useConsultaPrepago';
import { estadosAtencion,modalidadesPrepago,filtrarAtenciones,indicadoresAtencion,importePrepago,transicionesAtencion,
  type AtencionPrepago,type BandejaPrepago,type DiagnosticoPlan,type DiagnosticoPrepago } from '../../types/prepago';
import { RevisarAtencionPrepago } from './RevisarAtencionPrepago';
import { DetallePrepago } from './DetallePrepago';

function Indicadores({datos}:{datos:BandejaPrepago|null}) {
  const k=datos?indicadoresAtencion(datos.items):null;
  const items=[['En bandeja',k?.total,Inbox,'bg-brand-50 text-brand-700'],['Recibidas',k?.recibidas,Clock,'bg-amber-50 text-amber-700'],
    ['En revisión',k?.revision,ClipboardCheck,'bg-sky-50 text-sky-700'],['Requieren información',k?.informacion,MessageSquare,'bg-violet-50 text-violet-700']] as const;
  return <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-4">{items.map(([label,value,Icon,color])=><Card key={label} className="p-4">
    <div className="flex items-center justify-between gap-2"><p className="text-xs font-semibold text-brand-500">{label}</p>
    <span className={'rounded-lg p-2 '+color}><Icon className="h-5 w-5" aria-hidden="true"/></span></div>
    <p className="mt-2 text-2xl font-bold tabular-nums text-brand-950">{value??'—'}</p></Card>)}</div>;
}
function BandejaTabla({items,editar,onSelect}:{items:AtencionPrepago[];editar:boolean;onSelect:(a:AtencionPrepago)=>void}) {
  if(!items.length)return <EmptyState title="Sin solicitudes en la vista" description="Cuando haya atenciones abiertas aparecerán aquí." />;
  return <Table head={<><TH>Venta</TH><TH>Modalidad</TH><TH align="right">Monto referencial</TH><TH>Estado</TH><TH>Fecha</TH><TH>Acción</TH></>}>
    {items.map(a=><TR key={a.idSolicitud}><TD className="font-semibold">{a.codigoVenta}{!a.planVigente&&<p className="text-xs text-amber-700">Plan histórico</p>}</TD>
      <TD>{modalidadesPrepago[a.modalidad]}</TD><TD align="right">{importePrepago(a.montoReferencial)}</TD>
      <TD><StatusBadge status={estadosAtencion[a.estado]}/>{a.mensajeFinanzas&&<p className="mt-1 max-w-xs break-words text-xs">{a.mensajeFinanzas}</p>}</TD>
      <TD>{new Date(a.creadoEn).toLocaleDateString('es-PE',{timeZone:'America/Lima'})}</TD>
      <TD>{editar&&transicionesAtencion(a.estado).length>0?<Button size="sm" onClick={()=>onSelect(a)}>Revisar</Button>:<span className="text-xs">Consulta</span>}</TD>
    </TR>)}</Table>;
}
function Diagnosticos({datos,onSelect}:{datos:DiagnosticoPrepago;onSelect:(p:DiagnosticoPlan)=>void}) {
  if(!datos.items.length)return <EmptyState title="Sin planes activos"/>;
  return <Table head={<><TH>Venta</TH><TH>Versión</TH><TH>Contrato</TH><TH>Cuotas exigibles</TH><TH>Conciliación</TH><TH>Acción</TH></>}>
    {datos.items.map(p=><TR key={p.id_plan_pago}><TD className="font-semibold">{p.codigo_venta}</TD><TD>V{p.numero_version}</TD>
      <TD><StatusBadge status={p.requiereRevisionContractual?'Requiere revisión':'Evidencia registrada'} className={p.requiereRevisionContractual?'bg-amber-50 text-amber-800 border-amber-200':''}/></TD>
      <TD>{p.exigibles}{p.parciales>0&&<span className="ml-2 text-xs">Parciales: {p.parciales}</span>}</TD>
      <TD>{p.pagos_por_conciliar?'Pendiente':'Sin pendientes detectados'}</TD><TD><Button size="sm" onClick={()=>onSelect(p)}>Ver detalle</Button></TD></TR>)}
    </Table>;
}
export function AmortizacionesFinanzasPanel() {
  const {can}=useAuth();
  const [revision,setRevision]=useState(0);
  const [texto,setTexto]=useState('');
  const [estado,setEstado]=useState('TODOS');
  const [atencion,setAtencion]=useState<AtencionPrepago|null>(null);
  const [plan,setPlan]=useState<DiagnosticoPlan|null>(null);
  const a=useConsultaPrepago(prepagoBackend.atenciones,revision);
  const d=useConsultaPrepago(prepagoBackend.diagnostico,revision);
  const recargar=()=>setRevision(v=>v+1);
  return <div className="space-y-4">
    <Alert tone="warning" title="Amortizaciones · atención no vinculante">La aplicación de dinero, cotización definitiva y rectificación monetaria siguen bloqueadas. Esta sección permite atención y diagnóstico.</Alert>
    <Indicadores datos={a.datos}/>
    <Card><CardHeader title="Solicitudes de atención" description="Bandeja de solicitudes abiertas; máximo 100 registros. Importes en moneda del contrato."
      actions={<Button icon={RefreshCw} disabled={a.cargando||d.cargando} onClick={recargar}>Actualizar</Button>}/>
      <div className="grid gap-3 p-4 sm:grid-cols-2"><SearchInput value={texto} onValueChange={setTexto} placeholder="Buscar venta o modalidad"/>
        <Select aria-label="Estado de atención" value={estado} onChange={e=>setEstado(e.target.value)}><option value="TODOS">Todos los estados</option>
          {(['RECIBIDA','EN_REVISION','REQUIERE_INFORMACION'] as const).map(e=><option key={e} value={e}>{estadosAtencion[e]}</option>)}</Select></div>
      {a.cargando&&<p role="status" className="p-4 text-sm text-brand-500">Cargando solicitudes…</p>}
      {a.error&&<Alert tone="danger" title="Bandeja no disponible" className="m-4">{a.error}</Alert>}
      {a.datos&&<BandejaTabla items={filtrarAtenciones(a.datos.items,texto,estado)} editar={can('finance.edit')} onSelect={setAtencion}/>}
    </Card>
    <Card><CardHeader title="Diagnóstico de financiamientos activos" description="Control de contratos, cuotas y conciliación. No determina elegibilidad definitiva."/>
      {d.cargando&&<p role="status" className="p-4 text-sm text-brand-500">Consultando planes…</p>}
      {d.error&&<Alert tone="danger" title="Diagnóstico no disponible" className="m-4">{d.error}</Alert>}
      {d.datos&&<Diagnosticos datos={d.datos} onSelect={setPlan}/>}
    </Card>
    <HistorialAtencionesPrepago revision={revision}/>
    {atencion&&<RevisarAtencionPrepago key={atencion.idSolicitud+'-'+atencion.versionRevision} item={atencion} onClose={()=>setAtencion(null)} onCambio={recargar}/>}
    {plan&&<DetallePrepago plan={plan} onClose={()=>setPlan(null)}/>}
  </div>;
}
