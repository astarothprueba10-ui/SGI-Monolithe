import { useCallback, useEffect, useMemo, useRef, useState } from 'react';
import { useLocation } from 'react-router-dom';
import { ReportesAsesoresPanel } from '../components/advisors/ReportesAsesoresPanel';
import { toast } from 'sonner';
import { CheckIcon, FileTextIcon, RefreshCw, Users, ReceiptText, CircleCheck, Lock } from 'lucide-react';
import { PageHeader } from '../components/ui/PageHeader';
import { Card } from '../components/ui/Card';
import { Button } from '../components/ui/Button';
import { SearchInput } from '../components/ui/Field';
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
import { AsistenciaAsesoresPanel } from '../components/advisors/AsistenciaAsesoresPanel';
import { LiquidacionesAsesoresPanel } from '../components/advisors/LiquidacionesAsesoresPanel';
import { commissionsService, type CommissionSettlement } from '../services/commissionsService';
import { currency, number } from '../utils/format';

type AdvisorsTab = 'asesores' | 'liquidaciones' | 'condiciones' | 'motor' | 'recuperaciones' | 'asistencia' | 'quincenas' | 'reportes';

export function Advisors() {
  const {can}=useAuth();
  const [historial,setHistorial]=useState<string|null>(null);
  const [aprobando,setAprobando]=useState<string|null>(null);
  const [tab, setTab] = useState<AdvisorsTab>('reportes');
  const [expediente,setExpediente]=useState<number|null>(null);
  const location=useLocation();
  const puedeCondiciones=can('advisors.conditions_view'),puedeLaboral=can('advisors.labor_configure'),puedeComercial=can('advisors.commercial_configure');
  useEffect(()=>{
    const p=new URLSearchParams(location.search).get('tab');
    const destino:AdvisorsTab=p==='asesores'||p==='liquidaciones'||p==='reportes'||(p==='condiciones'&&puedeCondiciones)||((p==='asistencia'||p==='quincenas')&&puedeLaboral)||((p==='motor'||p==='recuperaciones')&&puedeComercial)?p:'reportes';
    setTab(destino);setHistorial(null);setExpediente(null);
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
  const filteredSettlements = useMemo(() => settlements.filter((item) =>
    !search || [item.advisorName, item.code, item.saleCode, item.lotCode]
      .some((value) => String(value??'').toLowerCase().includes(search))
  ), [settlements, search]);

  const formatMonto=(monto:number,codigo?:string)=>codigo&&codigo!=='PEN'?new Intl.NumberFormat('es-PE',{style:'currency',currency:codigo}).format(monto):currency(monto);
  const totalPorMoneda=(items:CommissionSettlement[])=>{
    const grupos=new Map<string,number>();
    for(const item of items){const moneda=item.currencyCode||'PEN';grupos.set(moneda,(grupos.get(moneda)??0)+item.amount);}
    return grupos.size?[...grupos.entries()].map(([moneda,valor])=>formatMonto(valor,moneda)).join(' · '):currency(0);
  };
  const totalCommissions=totalPorMoneda(settlements.filter(x=>x.status!=='Anulada'));
  const approvedCommissions=totalPorMoneda(settlements.filter(x=>x.status==='Aprobada'&&!x.blocked&&!x.settlementId));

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
          { icon:Lock,tone:'text-amber-700 bg-amber-50',label: 'Comisiones bloqueadas por anulación', description:'Pendientes o aprobadas con una solicitud de anulación que impide su procesamiento.', value: settlementsLoading || settlementsError ? '—' : totalPorMoneda(settlements.filter(x=>x.blocked)) }
        ].map((item) => (
          <Card key={item.label} className="p-5">
            <div className="flex items-center gap-3"><div className={'rounded-lg p-2 '+item.tone}><item.icon className="h-5 w-5"/></div><div><p className="text-[12px] text-brand-500">{item.label}</p>
            <p className="mt-1 text-[22px] font-semibold tabular text-brand-900">{item.value}</p>{item.description&&<p className="mt-1 text-[11px] leading-snug text-brand-500">{item.description}</p>}</div></div>
          </Card>
        ))}
      </div>

      {(advisorsError||settlementsError)&&<div role="alert" className="mb-4 flex flex-wrap items-center justify-between gap-3 rounded-lg border border-rose-200 bg-rose-50 p-3 text-sm text-rose-800"><div><p className="font-semibold">No se pudo consultar el resumen general.</p><p>{advisorsError||settlementsError}</p><p className="text-xs">Los guiones indican información no disponible, no saldos en cero.</p></div><Button size="sm" icon={RefreshCw} onClick={()=>void fetchResumen()}>Reintentar</Button></div>}
      <Tabs
        className="mb-5"
        active={tab}
        onChange={(value) => { if (value === 'reportes' || value === 'asesores' || value === 'liquidaciones' || (value === 'condiciones' && can('advisors.conditions_view')) || ((value==='asistencia'||value==='quincenas')&&can('advisors.labor_configure')) || ((value === 'motor' || value === 'recuperaciones') && can('advisors.commercial_configure'))) {setTab(value);setHistorial(null);if(value==='reportes')setExpediente(null);if(value==='liquidaciones')void fetchResumen();} }}
        items={[
          { id:'reportes',label:'Reportes de asesoría comercial' },
          { id: 'asesores', label: 'Asesores comerciales', count: advisorsLoading?null:advisorsError?undefined:advisors.length },
          { id: 'liquidaciones', label: 'Comisiones por venta', count: settlementsLoading?null:settlementsError?undefined:settlements.length },
          ...(can('advisors.labor_configure')?[{id:'asistencia',label:'Horarios y asistencia'},{id:'quincenas',label:'Bonos y liquidaciones'}]:[]),
          ...(can('advisors.conditions_view')?[{id:'condiciones',label:'Condiciones económicas'}]:[]),
          ...(can('advisors.commercial_configure')?[{id:'motor',label:'Motor y regularización'},{id:'recuperaciones',label:'Recuperaciones'}]:[])
        ]}
      />

      {tab==='reportes'?<ReportesAsesoresPanel key={expediente??'general'} inicial={expediente}/>:tab==='condiciones' && can('advisors.conditions_view')?<CondicionesEconomicasPanel/>:tab==='motor'&&can('advisors.commercial_configure')?<MotorComisionesPanel onCambio={()=>void fetchResumen()}/>:tab==='recuperaciones'&&can('advisors.commercial_configure')?<RecuperacionesComisionesPanel onCambio={()=>void fetchResumen()}/>:tab==='asistencia'&&can('advisors.labor_configure')?<AsistenciaAsesoresPanel/>:tab==='quincenas'&&can('advisors.labor_configure')?<LiquidacionesAsesoresPanel/>:<Card>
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
                  <TD align="right" className="font-semibold">{number(Number(advisor.leads_activos) || 0)}</TD><TD><Button size="sm" icon={FileTextIcon} onClick={()=>{setExpediente(Number(advisor.id_asesor));setTab('reportes');}}>Ver expediente</Button></TD>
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
              title="Sin liquidaciones"
              description="No existen liquidaciones para la búsqueda seleccionada."
            />
          ) : (
            <Table head={<>
              <TH>Código</TH>
              <TH>Asesor</TH>
              <TH>Venta / Lote</TH>
              <TH>Modalidad</TH>
              <TH align="right">Precio venta</TH>
              <TH align="right">Tasa / participación</TH>
              <TH align="right">Comisión</TH>
              <TH>Contrato</TH>
              <TH>Estado</TH>
              <TH align="right">Acciones</TH>
            </>}>
              {filteredSettlements.map((item) => (
                <TR key={item.id}>
                  <TD className="font-mono text-[12px] font-semibold text-brand-900">{item.code}</TD>
                  <TD className="font-medium">{item.advisorName}</TD>
                  <TD>
                    <div className="font-mono text-[12px] text-brand-800">{item.saleCode}</div>
                    <div className="text-[11px] text-brand-400">{item.lotCode}</div>
                  </TD>
                  <TD className="text-brand-600">{item.modality}</TD>
                  <TD align="right" className="font-mono">{formatMonto(item.salePrice,item.currencyCode)}</TD>
                  <TD align="right" className="font-mono font-medium text-brand-700">{item.rate}% · {item.participation??100}%</TD>
                  <TD align="right" className="font-mono font-semibold text-brand-900">{formatMonto(item.amount,item.currencyCode)}</TD>
                  <TD>
                    <Badge tone={item.contractStatus.toUpperCase() === 'VIGENTE' ? 'accent' : 'neutral'}>
                      {item.contractStatus}
                    </Badge>
                  </TD>
                  <TD>
                    <Badge tone={item.status === 'Aprobada' && !item.blocked ? 'brand' : 'neutral'}>{item.blocked?'Bloqueada':item.status}</Badge>
                    {item.settlementId&&<p className="mt-1 text-xs text-brand-600">LIQ-{item.settlementId} · {item.settlementStatus==='PAGADA'?'Pagada':'Reservada en liquidación'}</p>}
                    {item.blocked&&<p className="mt-1 text-xs text-amber-800">{item.status} · Anulación #{item.cancellationId}</p>}
                    {item.recoveryStatus&&<p className="mt-1 text-xs text-brand-600">{({PENDIENTE_EVALUACION:'Recuperación por evaluar',REQUIERE_CONCILIACION:'Requiere conciliación',SIN_RECUPERACION:'Sin recuperación',RECUPERACION_AUTORIZADA:'Recuperación autorizada'} as Record<string,string>)[item.recoveryStatus]??item.recoveryStatus}</p>}
                    {item.cancelledBy&&<p className="mt-1 text-xs text-brand-500">Anulada por {item.cancelledBy}</p>}
                    {item.cancellationReason&&<p className="mt-1 max-w-56 text-xs text-brand-500">{item.cancellationReason}</p>}
                  </TD>
                  <TD align="right">
                    {item.status === 'Pendiente' && !item.blocked && item.origin && can('advisors.commercial_configure') ? (
                      <Gate permission="advisors.approve">
                        <Button size="sm" variant="primary" icon={CheckIcon}
                          disabled={aprobando!==null} onClick={() => void handleApproveDevengo(item.id)}>
                          {aprobando===item.id?'Confirmando…':'Aprobar con MFA'}
                        </Button>
                      </Gate>
                    ) : (
                      <span className="text-[12px] text-brand-500">{item.blocked?'No disponible':item.approvedBy?`Por ${item.approvedBy}`:item.status}</span>
                    )}
                    {can('advisors.commercial_configure')&&<div className="mt-2"><Button size="sm" onClick={()=>setHistorial(item.id)}>Historial</Button></div>}
                  </TD>
                </TR>
              ))}
            </Table>
          )
        )}
      </Card>}
      {tab==='liquidaciones'&&historial&&can('advisors.commercial_configure')&&<HistorialAnulacionComision key={historial} id={historial} onCerrar={()=>setHistorial(null)}/>}
    </div>
  );
}
