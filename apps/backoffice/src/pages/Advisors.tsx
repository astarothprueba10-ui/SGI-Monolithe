import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useLocation, useNavigate } from 'react-router-dom';
import { ReportesAsesoresPanel } from '../components/advisors/ReportesAsesoresPanel';
import { toast } from 'sonner';
import { CheckIcon, FileTextIcon, EyeIcon, ArrowLeft, RefreshCw, Users, ReceiptText, CircleCheck, Lock } from 'lucide-react';
import { PageHeader } from '../components/ui/PageHeader';
import { Card } from '../components/ui/Card';
import { Modal } from '../components/ui/Modal';
import { Button, IconButton } from '../components/ui/Button';
import { SearchInput, Select } from '../components/ui/Field';
import { Table, TD, TH, TR } from '../components/ui/Table';
import { StatusBadge, Badge } from '../components/ui/Badge';
import { Tabs } from '../components/ui/Tabs';
import { EmptyState } from '../components/ui/Feedback';
import { Gate } from '../components/auth/PermissionRoute';
import { useAuth } from '../contexts/AuthContext';
import { CondicionesEconomicasPanel } from '../components/advisors/CondicionesEconomicasPanel';
import { MotorComisionesPanel } from '../components/advisors/MotorComisionesPanel';
import { RecuperacionesComisionesPanel, HistorialAnulacionComision } from '../components/advisors/RecuperacionesComisionesPanel';
import type { CrmAdvisor } from '../services/crmBackend';
import { IncidenciasLaboralesPanel } from '../components/advisors/IncidenciasLaboralesPanel';
import { AsistenciaAsesoresPanel } from '../components/advisors/AsistenciaAsesoresPanel';
import { LiquidacionesAsesoresPanel } from '../components/advisors/LiquidacionesAsesoresPanel';
import { commissionsService, type CommissionSettlement } from '../services/commissionsService';
import { currency, number } from '../utils/format';

type AdvisorsTab = 'asesores' | 'liquidaciones' | 'condiciones' | 'motor' | 'recuperaciones' | 'asistencia' | 'incidencias' | 'quincenas' | 'reportes';

export function Advisors() {
  const {can}=useAuth();
  const [historial,setHistorial]=useState<string|null>(null);
  const [aprobando,setAprobando]=useState<string|null>(null);
  const [tab, setTab] = useState<AdvisorsTab>('reportes');
  const [detalleId,setDetalleId]=useState<string|null>(null);
  const [proyecto,setProyecto]=useState('');const [lote,setLote]=useState('');const [estado,setEstado]=useState('');
  const location=useLocation();const navigate=useNavigate();
  const parametros=new URLSearchParams(location.search);
  const idExpediente=parametros.get('tab')==='expediente'&&/^\d+$/.test(parametros.get('asesor')??'')?Number(parametros.get('asesor')):null;
  const puedeCondiciones=can('advisors.conditions_view'),puedeLaboral=can('advisors.labor_configure'),puedeComercial=can('advisors.commercial_configure');
  useEffect(()=>{
    const p=new URLSearchParams(location.search).get('tab');
    const destino:AdvisorsTab=p==='expediente'?'asesores':p==='asesores'||p==='liquidaciones'||p==='reportes'||(p==='condiciones'&&puedeCondiciones)||((p==='asistencia'||p==='incidencias'||p==='quincenas')&&puedeLaboral)||((p==='motor'||p==='recuperaciones')&&puedeComercial)?p:'reportes';
    setTab(destino);setHistorial(null);setDetalleId(null);
  },[location.key,location.search,puedeCondiciones,puedeLaboral,puedeComercial]);
  const [query, setQuery] = useState('');
  const [advisors, setAdvisors] = useState<CrmAdvisor[]>([]);
  const [settlements, setSettlements] = useState<CommissionSettlement[]>([]);
  const [advisorsLoading, setAdvisorsLoading] = useState(true);
  const [settlementsLoading, setSettlementsLoading] = useState(true);
  const [advisorsError, setAdvisorsError] = useState<string | null>(null);
  const [settlementsError, setSettlementsError] = useState<string | null>(null);

  const secuencia=useRef(0);
  const fetchResumen=useCallback(async()=>{
    const n=++secuencia.current;
    setAdvisorsLoading(true);setSettlementsLoading(true);setAdvisorsError(null);setSettlementsError(null);
    try{
      const r=await commissionsService.getResumen();
      if(n!==secuencia.current)return;
      setAdvisors(r.asesores);setSettlements(r.comisiones);
    }catch(e:unknown){
      if(n!==secuencia.current)return;
      const mensaje=e instanceof Error?e.message:'No se pudo consultar el resumen.';
      setAdvisorsError(mensaje);setSettlementsError(mensaje);
    }finally{if(n===secuencia.current){setAdvisorsLoading(false);setSettlementsLoading(false);}}
  },[]);
  useEffect(()=>{void fetchResumen();return()=>{secuencia.current++;};},[fetchResumen]);

  const handleApproveDevengo = async (commissionId: string) => {
    if(aprobando!==null)return;
    setAprobando(commissionId);
    try {
      const result = await commissionsService.approveCommission(Number.parseInt(commissionId, 10));
      toast.success(result?.mensaje || 'Devengo aprobado conforme al contrato vigente');
      await fetchResumen();
    } catch (error: unknown) {
      toast.error(error instanceof Error ? error.message : 'No fue posible aprobar el devengo.');
    } finally {setAprobando(null);}
  };

  const search = query.trim().toLowerCase();
  const filteredAdvisors = useMemo(() => advisors.filter((advisor) =>
    !search || [advisor.nombre_completo, advisor.codigo, advisor.email, advisor.telefono]
      .some((value) => String(value??'').toLowerCase().includes(search))
  ), [advisors, search]);
  const situacion=(item:CommissionSettlement)=>item.blocked?'Bloqueada':item.status==='Aprobada'&&item.settlementId?'Reservada':item.status;
  const proyectos=useMemo(()=>[...new Map(settlements.filter(x=>x.projectId!=null).map(x=>[String(x.projectId),x.projectName??'Proyecto '+x.projectId])).entries()].sort((a,b)=>a[1].localeCompare(b[1])),[settlements]);
  const lotes=useMemo(()=>[...new Map(settlements.filter(x=>!proyecto||String(x.projectId)===proyecto).map(x=>[String(x.lotId??x.lotCode),x.lotCode])).entries()].sort((a,b)=>a[1].localeCompare(b[1])),[settlements,proyecto]);
  const filteredSettlements = useMemo(() => settlements.filter(item=>
    (!proyecto||String(item.projectId)===proyecto)&&(!lote||String(item.lotId??item.lotCode)===lote)&&(!estado||situacion(item)===estado)&&
    (!search || [item.advisorName,item.code,item.saleCode,item.lotCode,item.projectName].some(value=>String(value??'').toLowerCase().includes(search)))
  ),[settlements,search,proyecto,lote,estado]);
  const detalle=settlements.find(x=>x.id===detalleId);

  const formatMonto=(monto:number,codigo?:string)=>codigo&&codigo!=='PEN'?new Intl.NumberFormat('es-PE',{style:'currency',currency:codigo}).format(monto):currency(monto);
  const totalPorMoneda=(items:CommissionSettlement[])=>{
    const grupos=new Map<string,number>();
    for(const item of items){const moneda=item.currencyCode||'PEN';grupos.set(moneda,(grupos.get(moneda)??0)+item.amount);}
    return grupos.size?[...grupos.entries()].map(([moneda,valor])=>formatMonto(valor,moneda)).join(' · '):currency(0);
  };
  const totalCommissions=totalPorMoneda(settlements.filter(x=>x.status!=='Anulada'));
  const approvedCommissions=totalPorMoneda(settlements.filter(x=>x.status==='Aprobada'&&!x.blocked&&!x.settlementId));

  if(idExpediente!==null&&Number.isSafeInteger(idExpediente)&&idExpediente>0){const ficha=advisors.find(x=>Number(x.id_asesor)===idExpediente);return <div className="space-y-4"><PageHeader title="Expediente del asesor" description="Historial individual comercial y económico según tus permisos."/><Button icon={ArrowLeft} onClick={()=>navigate('/asesores?tab=asesores')}>Volver a asesores comerciales</Button>{ficha&&<Card className="p-5"><p className="text-xs text-brand-500">{ficha.codigo}</p><h2 className="text-lg font-semibold">{ficha.nombre_completo}</h2><div className="mt-2 flex flex-wrap gap-4 text-sm text-brand-600"><span>{ficha.email}</span><span>{ficha.telefono}</span><span>Cartera actual: {ficha.leads_activos}</span></div></Card>}<ReportesAsesoresPanel key={idExpediente} inicial={idExpediente} modoExpediente/></div>;}
  return (
    <div>
      <PageHeader
        title="Asesores y comisiones"
        description="Equipo comercial, cartera vigente y pago de comisiones."
      />
      <p className="mb-2 text-xs font-medium text-brand-500">Resumen general · todos los periodos</p>
      <div className="mb-5 grid grid-cols-1 gap-4 sm:grid-cols-2 xl:grid-cols-4">
        {[
          { icon:Users,tone:'text-brand-700 bg-brand-50',label: 'Asesores operativos', value: advisorsLoading || advisorsError ? '—' : number(advisors.length) },
          { icon:ReceiptText,tone:'text-amber-700 bg-amber-50',label: 'Comisiones generadas', value: settlementsLoading || settlementsError ? '—' : totalCommissions },
          { icon:CircleCheck,tone:'text-emerald-700 bg-emerald-50',label: 'Comisiones aprobadas disponibles', value: settlementsLoading || settlementsError ? '—' : approvedCommissions },
          { icon:Lock,tone:'text-amber-700 bg-amber-50',label: 'Comisiones bloqueadas por anulación', value: settlementsLoading || settlementsError ? '—' : totalPorMoneda(settlements.filter(x=>x.blocked)) }
        ].map((item) => (
          <Card key={item.label} className="p-5">
            <div className="flex items-center gap-3"><div className={'rounded-lg p-2 '+item.tone}><item.icon className="h-5 w-5"/></div><div><p className="text-[12px] text-brand-500">{item.label}</p>
            <p className="mt-1 text-[22px] font-semibold tabular text-brand-900">{item.value}</p></div></div>
          </Card>
        ))}
      </div>

      {(advisorsError||settlementsError)&&<div role="alert" className="mb-4 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-rose-200 bg-rose-50 p-3 text-sm text-rose-800"><div><p className="font-semibold">No se pudo consultar el resumen general.</p><p>{advisorsError||settlementsError}</p><p className="text-xs">Los guiones indican información no disponible, no saldos en cero.</p></div><Button size="sm" icon={RefreshCw} onClick={()=>void fetchResumen()}>Reintentar</Button></div>}
      <Tabs
        className="mb-5"
        active={tab}
        onChange={(value) => { if (value === 'reportes' || value === 'asesores' || value === 'liquidaciones' || (value === 'condiciones' && can('advisors.conditions_view')) || ((value==='asistencia'||value==='incidencias'||value==='quincenas')&&can('advisors.labor_configure')) || ((value === 'motor' || value === 'recuperaciones') && can('advisors.commercial_configure'))) {setTab(value);setHistorial(null);setDetalleId(null);setQuery('');if(value==='liquidaciones')void fetchResumen();} }}
        items={[
          { id:'reportes',label:'Reportes de asesoría comercial' },
          { id: 'asesores', label: 'Asesores comerciales', count: advisorsLoading?null:advisorsError?undefined:advisors.length },
          { id: 'liquidaciones', label: 'Comisiones por venta', count: settlementsLoading?null:settlementsError?undefined:settlements.length },
          ...(can('advisors.labor_configure')?[{id:'asistencia',label:'Horarios y asistencia'},{id:'incidencias',label:'Incidencias laborales'},{id:'quincenas',label:'Bonos y liquidaciones'}]:[]),
          ...(can('advisors.conditions_view')?[{id:'condiciones',label:'Condiciones económicas'}]:[]),
          ...(can('advisors.commercial_configure')?[{id:'motor',label:'Motor de comisiones'},{id:'recuperaciones',label:'Histórico de recuperaciones'}]:[])
        ]}
      />

      {tab==='reportes'?<ReportesAsesoresPanel/>:tab==='condiciones' && can('advisors.conditions_view')?<CondicionesEconomicasPanel/>:tab==='motor'&&can('advisors.commercial_configure')?<MotorComisionesPanel onCambio={()=>void fetchResumen()}/>:tab==='recuperaciones'&&can('advisors.commercial_configure')?<RecuperacionesComisionesPanel onCambio={()=>void fetchResumen()}/>:tab==='asistencia'&&can('advisors.labor_configure')?<AsistenciaAsesoresPanel/>:tab==='incidencias'&&puedeLaboral?<IncidenciasLaboralesPanel permitePolitica={puedeComercial}/>:tab==='quincenas'&&can('advisors.labor_configure')?<LiquidacionesAsesoresPanel/>:<Card>
        <div className="flex flex-wrap items-center justify-between gap-3 border-b border-brand-100 px-5 py-3.5">
          <SearchInput
            value={query}
            onValueChange={setQuery}
            placeholder={tab === 'asesores' ? 'Buscar asesor, código o contacto…' : 'Buscar comisión, asesor, venta o lote…'}
            className="w-full sm:w-80"
          />
          <Button size="sm" icon={RefreshCw} onClick={() => void fetchResumen()}>
            Actualizar
          </Button>
        </div>

        {tab==='liquidaciones'&&<div className="grid gap-3 border-b border-brand-100 px-5 py-3 sm:grid-cols-2 xl:grid-cols-4"><label className="text-xs font-medium text-brand-600">Proyecto<Select aria-label="Proyecto" className="mt-1" value={proyecto} onChange={e=>{setProyecto(e.target.value);setLote('');}}><option value="">Todos los proyectos</option>{proyectos.map(([id,n])=><option key={id} value={id}>{n}</option>)}</Select></label><label className="text-xs font-medium text-brand-600">Lote<Select aria-label="Lote" className="mt-1" value={lote} onChange={e=>setLote(e.target.value)}><option value="">Todos los lotes</option>{lotes.map(([id,n])=><option key={id} value={id}>{n}</option>)}</Select></label><label className="text-xs font-medium text-brand-600">Estado<Select aria-label="Estado de comisión" className="mt-1" value={estado} onChange={e=>setEstado(e.target.value)}><option value="">Todos los estados</option>{['Pendiente','Aprobada','Reservada','Bloqueada','Pagada','Anulada'].map(n=><option key={n}>{n}</option>)}</Select></label><div className="flex items-end"><Button onClick={()=>{setProyecto('');setLote('');setEstado('');setQuery('');}}>Limpiar filtros</Button></div></div>}
        {tab === 'asesores' && (
          advisorsLoading ? (
            <p className="p-6 text-sm text-brand-500">Cargando asesores desde el Core Service...</p>
          ) : advisorsError ? (
            <div role="alert" className="p-6 text-sm text-rose-700">
              No fue posible cargar la nómina de asesores: {advisorsError}
            </div>
          ) : filteredAdvisors.length === 0 ? (
            <EmptyState
              title="Sin asesores operativos"
              description="No hay trabajadores con cuenta activa y rol ASESOR vigente que coincidan con la búsqueda."
            />
          ) : (
            <Table head={<>
              <TH>Código</TH>
              <TH>Asesor comercial</TH>
              <TH>Correo corporativo</TH>
              <TH>Teléfono directo</TH>
              <TH>Estado</TH>
              <TH align="right">Cartera actual</TH><TH>Expediente</TH>
            </>}>
              {filteredAdvisors.map((advisor) => (
                <TR key={advisor.id_asesor}>
                  <TD className="font-mono text-[12px] font-semibold text-brand-800">{advisor.codigo}</TD>
                  <TD className="font-medium text-brand-900">{advisor.nombre_completo}</TD>
                  <TD className="text-brand-600">{advisor.email}</TD>
                  <TD className="text-brand-600">{advisor.telefono}</TD>
                  <TD><StatusBadge status={advisor.activo ? 'Activo' : 'Inactivo'} /></TD>
                  <TD align="right" className="font-semibold">{number(Number(advisor.leads_activos) || 0)}</TD><TD><Button size="sm" icon={FileTextIcon} onClick={()=>navigate('/asesores?tab=expediente&asesor='+encodeURIComponent(String(advisor.id_asesor)))}>Ver expediente</Button></TD>
                </TR>
              ))}
            </Table>
          )
        )}

        {tab === 'liquidaciones' && (
          settlementsLoading ? (
            <p className="p-6 text-sm text-brand-500">Cargando liquidaciones...</p>
          ) : settlementsError ? (
            <div role="alert" className="p-6 text-sm text-rose-700">
              No fue posible cargar las liquidaciones: {settlementsError}
            </div>
          ) : filteredSettlements.length === 0 ? (
            <EmptyState
              icon={FileTextIcon}
              title="Sin comisiones"
              description="No existen comisiones que coincidan con los filtros seleccionados."
            />
          ) : (
            <Table columnWidths={[100,210,235,135,120,70]} head={<><TH>Código</TH><TH>Asesor</TH><TH>Proyecto / lote</TH><TH align="right">Comisión</TH><TH>Estado</TH><TH align="center">Ver</TH></>}>
              {filteredSettlements.map(item=><TR key={item.id}><TD className="font-mono font-semibold text-brand-900">{item.code}</TD><TD className="font-medium">{item.advisorName}</TD><TD><p className="font-medium">{item.projectName??'Proyecto no identificado'} · {item.lotCode}</p><p className="text-xs text-brand-500">{item.saleCode}</p></TD><TD align="right" className="font-semibold text-brand-900">{formatMonto(item.amount,item.currencyCode)}</TD><TD><Badge tone={situacion(item)==='Aprobada'||situacion(item)==='Pagada'?'accent':'neutral'}>{situacion(item)}</Badge></TD><TD align="center"><IconButton icon={EyeIcon} label={'Ver comisión '+item.code} onClick={()=>{setDetalleId(item.id);setHistorial(null);}}/></TD></TR>)}
            </Table>
          )
        )}
      </Card>}
      {tab==='liquidaciones'&&detalle&&<Modal open title={'Comisión '+detalle.code} description={detalle.advisorName} width="max-w-xl" onClose={()=>{if(aprobando===null){setDetalleId(null);setHistorial(null);}}} footer={<><Button disabled={aprobando!==null} onClick={()=>{setDetalleId(null);setHistorial(null);}}>Cerrar</Button>{can('advisors.commercial_configure')&&<Button disabled={aprobando!==null} onClick={()=>setHistorial(historial===detalle.id?null:detalle.id)}>{historial===detalle.id?'Ocultar historial':'Ver historial'}</Button>}{detalle.status==='Pendiente'&&!detalle.blocked&&detalle.origin&&can('advisors.commercial_configure')&&<Gate permission="advisors.approve"><Button variant="primary" icon={CheckIcon} disabled={aprobando!==null} onClick={()=>void handleApproveDevengo(detalle.id)}>{aprobando===detalle.id?'Confirmando…':'Aprobar con MFA'}</Button></Gate>}</>}>
      <div className="space-y-4"><div className="flex items-center justify-between rounded-xl bg-brand-50 p-4"><div><p className="text-xs text-brand-500">Comisión calculada</p><p className="text-2xl font-semibold">{formatMonto(detalle.amount,detalle.currencyCode)}</p></div><Badge tone="neutral">{situacion(detalle)}</Badge></div>
      <dl className="grid grid-cols-2 gap-3 text-sm">{[['Proyecto',detalle.projectName??'No identificado'],['Lote',detalle.lotCode],['Venta',detalle.saleCode],['Modalidad',detalle.modality],['Precio de venta',formatMonto(detalle.salePrice,detalle.currencyCode)],['Tasa / participación',detalle.rate+'% · '+(detalle.participation??100)+'%'],['Contrato',detalle.contractCode+' · '+detalle.contractStatus],['Generación',detalle.generatedAt],['Liquidación',detalle.settlementId?'LIQ-'+detalle.settlementId+' · '+(detalle.settlementStatus??''):'Sin liquidación'],['Aprobación',detalle.approvedBy??'Pendiente']].map(([k,v])=><div key={k} className="min-w-0"><dt className="text-xs text-brand-500">{k}</dt><dd className="break-words font-medium">{v}</dd></div>)}</dl>
      {detalle.blocked&&<p className="rounded-lg bg-amber-50 p-3 text-sm text-amber-900">Bloqueada por solicitud de anulación #{detalle.cancellationId}. Estado económico: {detalle.status}.</p>}{detalle.recoveryStatus&&<p className="text-sm">Recuperación: {detalle.recoveryStatus.replace(/_/g,' ').toLowerCase()}</p>}{detalle.cancellationReason&&<p className="text-sm text-brand-600">{detalle.cancellationReason}</p>}{detalle.cancelledBy&&<p className="text-sm">Anulada por {detalle.cancelledBy}</p>}{historial===detalle.id&&can('advisors.commercial_configure')&&<HistorialAnulacionComision key={historial} id={historial} onCerrar={()=>setHistorial(null)}/>}</div></Modal>}
    </div>
  );
}
