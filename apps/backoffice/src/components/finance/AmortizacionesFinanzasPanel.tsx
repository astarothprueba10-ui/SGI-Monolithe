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
  type AtencionPrepago,type BandejaPrepago } from '../../types/prepago';
import { RevisarAtencionPrepago } from './RevisarAtencionPrepago';
import { BandejaOperacionesPrepago } from './BandejaOperacionesPrepago';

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
export function AmortizacionesFinanzasPanel() {
  const {can}=useAuth();
  const [revision,setRevision]=useState(0);
  const [texto,setTexto]=useState('');
  const [estado,setEstado]=useState('TODOS');
  const [atencion,setAtencion]=useState<AtencionPrepago|null>(null);
  const a=useConsultaPrepago(prepagoBackend.atenciones,revision);
  const recargar=()=>setRevision(v=>v+1);
  return <div className="space-y-4">
    <BandejaOperacionesPrepago revision={revision} onRefresh={recargar}/>
    <details className="space-y-3 rounded-lg border border-brand-100 bg-white p-4"><summary className="cursor-pointer font-semibold text-brand-900">Consultas de orientación financiera (sin pago)</summary>
    <Indicadores datos={a.datos}/>
    <Card><CardHeader title="Consultas del cliente" description="Solicitudes informativas; no son comprobantes ni ingresos."
      actions={<Button icon={RefreshCw} disabled={a.cargando} onClick={recargar}>Actualizar</Button>}/>
      <div className="grid gap-3 p-4 sm:grid-cols-2"><SearchInput value={texto} onValueChange={setTexto} placeholder="Buscar venta o modalidad"/>
        <Select aria-label="Estado de atención" value={estado} onChange={e=>setEstado(e.target.value)}><option value="TODOS">Todos los estados</option>
          {(['RECIBIDA','EN_REVISION','REQUIERE_INFORMACION'] as const).map(e=><option key={e} value={e}>{estadosAtencion[e]}</option>)}</Select></div>
      {a.cargando&&<p role="status" className="p-4 text-sm text-brand-500">Cargando solicitudes…</p>}
      {a.error&&<Alert tone="danger" title="Bandeja no disponible" className="m-4">{a.error}</Alert>}
      {a.datos&&<BandejaTabla items={filtrarAtenciones(a.datos.items,texto,estado)} editar={can('finance.edit')} onSelect={setAtencion}/>}
    </Card>
    <HistorialAtencionesPrepago revision={revision}/></details>
    {atencion&&<RevisarAtencionPrepago key={atencion.idSolicitud+'-'+atencion.versionRevision} item={atencion} onClose={()=>setAtencion(null)} onCambio={recargar}/>}
  </div>;
}
