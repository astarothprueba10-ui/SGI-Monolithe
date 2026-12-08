import {useEffect,useRef,useState} from 'react';
import {useLocation} from 'react-router-dom';
import {Clock,MessageSquare,CheckCircle2,XCircle,RefreshCw,ClipboardCheck,Eye} from 'lucide-react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {Alert,EmptyState} from '../ui/Feedback';
import {Select,SearchInput} from '../ui/Field';
import {Table,TH,TR,TD} from '../ui/Table';
import {StatusBadge} from '../ui/Badge';
import {Modal} from '../ui/Modal';
import {useAuth} from '../../contexts/AuthContext';
import {RevisarOperacionPrepago} from './RevisarOperacionPrepago';
import {useConsultaPrepago} from '../../hooks/useConsultaPrepago';
import {prepagoBackend} from '../../services/prepagoBackend';
import {estadosOperacionPrepago,filtrarOperacionesPrepago,modalidadesPrepago,importePrepago,type OperacionPrepago,type BandejaOperacionesPrepago as Bandeja} from '../../types/prepago';

function Indicadores({datos}:{datos:Bandeja|null}) {
 const k=datos?.indicadores;
 const items=[['Pendientes',k?.pendientes,Clock,'bg-amber-50 text-amber-700'],['Observadas',k?.observadas,MessageSquare,'bg-violet-50 text-violet-700'],
 ['Verificadas',k?.verificadas,ClipboardCheck,'bg-sky-50 text-sky-700'],['Aplicadas',k?.aplicadas,CheckCircle2,'bg-emerald-50 text-emerald-700'],
 ['Rechazadas',k?.rechazadas,XCircle,'bg-rose-50 text-rose-700']] as const;
 return <div className="grid gap-3 sm:grid-cols-2 xl:grid-cols-5">{items.map(([label,value,Icon,color])=><Card key={label} className="p-4">
 <div className="flex items-center justify-between"><p className="text-xs font-semibold text-brand-500">{label}</p><span className={'rounded-lg p-2 '+color}><Icon className="h-5 w-5"/></span></div>
 <p className="mt-2 text-2xl font-bold tabular-nums text-brand-950">{value??'—'}</p></Card>)}</div>;
}
function TablaOperaciones({items,onSelect}:{items:OperacionPrepago[];onSelect:(a:OperacionPrepago)=>void}) {
 if(!items.length)return <EmptyState title="Sin comprobantes de amortización en la vista" description="Los comprobantes recibidos de clientes aparecerán aquí; las consultas de orientación están separadas." />;
 return <Table showOverflowHint={false} columnWidths={[100,200,180,200,135,155,115,170,75]} head={<><TH>Fecha</TH><TH>Operación / cliente</TH><TH>Concepto / venta</TH><TH>Proyecto / lote</TH><TH>Método</TH><TH>Cuenta receptora</TH><TH align="right">Importe</TH><TH>Estado</TH><TH align="center">Acción</TH></>}>
 {items.map(a=><TR key={a.idSolicitud}><TD>{a.fechaDeclarada}</TD><TD><p className="font-semibold">{a.codigoSolicitud??a.codigoPago??'—'}</p><p className="text-xs text-brand-500">{a.cliente??'—'}</p></TD><TD><p>{modalidadesPrepago[a.modalidad]}</p><p className="text-xs text-brand-500">{a.codigoVenta}</p></TD><TD><p>{a.proyecto??'—'}</p><p className="text-xs text-brand-500">{a.lote??'—'}</p></TD><TD>{a.metodo??a.codigoMetodo}</TD><TD>{a.cuentaReceptora??'Sin cuenta registrada'}</TD>
 <TD align="right" className="whitespace-nowrap font-semibold">S/ {importePrepago(a.montoDeclarado)}</TD><TD><StatusBadge status={estadosOperacionPrepago[a.estado]}/></TD>
 <TD align="center"><Button size="sm" variant="secondary" icon={Eye} aria-label="Ver detalle de amortización" title="Ver detalle de amortización" onClick={()=>onSelect(a)}/></TD></TR>)}</Table>;
}
function DetalleOperacion({a,onClose,habilitado,onCambio}:{a:OperacionPrepago;onClose:()=>void;habilitado:boolean;onCambio:()=>void}) {
 const [errorArchivo,setErrorArchivo]=useState<string|null>(null);
 async function verArchivo(){try{setErrorArchivo(null);const r=await prepagoBackend.archivoOperacion(a.idCarga);const u=new URL(r.url);if(u.protocol!=='https:'||!u.hostname.endsWith('.supabase.co'))throw new Error('Enlace privado inválido.');window.open(u.href,'_blank','noopener,noreferrer');}catch(e){setErrorArchivo(e instanceof Error?e.message:'Archivo no disponible.');}}
 const importes=[['Capital anterior',a.capitalAntes],['Capital a amortizar',a.capitalExtraordinario],['Capital posterior propuesto',a.capitalDespues],
 ...(a.interesDevengado>0?[['Interés generado hasta la fecha',a.interesDevengado] as const]:[]),['Ahorro estimado',a.ahorroEstimado],['Importe cotizado',a.montoCotizado],['Importe declarado',a.montoDeclarado],
 ['Importe verificado',a.montoVerificado],['Ingreso registrado',a.ingresoAplicado]] as const;
 return <Modal open onClose={onClose} title={'Amortización · '+(a.codigoSolicitud??a.codigoVenta)} description="Consulta de evidencia y propuesta persistida, sin modificar el cronograma."
 footer={<Button onClick={onClose}>Cerrar</Button>} width="max-w-3xl">
 <div className="space-y-4"><p className="font-semibold">{modalidadesPrepago[a.modalidad]} · {estadosOperacionPrepago[a.estado]}</p>
 <div className="grid gap-3 sm:grid-cols-3">{importes.map(([label,n])=><Card key={label} className="p-3"><p className="text-xs text-brand-500">{label}</p><p className="font-bold">{importePrepago(n)}</p></Card>)}</div>
 <Card className="overflow-hidden"><div className="flex flex-wrap items-center justify-between gap-3 border-b border-brand-100 p-4"><div><h3 className="font-semibold text-brand-900">Comprobante registrado</h3><p className="mt-1 text-xs text-brand-500">Evidencia de la operación y datos de conciliación</p></div><StatusBadge status={estadosOperacionPrepago[a.estado]}/></div>
 <div className="space-y-4 p-4"><div className="flex flex-wrap items-center justify-between gap-3 rounded-lg border border-brand-100 bg-brand-50 p-3"><div className="min-w-0 flex-1"><p className="text-xs font-medium text-brand-500">Archivo adjunto</p><p className="mt-1 break-all text-sm font-semibold text-brand-900">{a.nombreArchivo}</p></div><Button variant="secondary" size="sm" icon={Eye} onClick={()=>void verArchivo()}>Ver comprobante</Button></div>
 {errorArchivo&&<p role="alert" className="text-sm text-rose-700">{errorArchivo}</p>}
 <div className="grid gap-4 sm:grid-cols-2">{[['Venta vinculada',a.codigoVenta],['Proyecto / lote',(a.proyecto??'—')+' · '+(a.lote??'—')],['Método de pago',a.metodo??a.codigoMetodo],['Cuenta receptora',a.cuentaReceptora??'Sin cuenta registrada'],['Fecha declarada',a.fechaDeclarada.split('-').reverse().join('/')],['Número de operación',a.numeroOperacion],['Código de pago',a.codigoPago??'Pendiente de aplicación'],['Fecha verificada',a.fechaVerificada?.split('-').reverse().join('/')??'Pendiente']].map(([label,value])=><div key={label} className="min-w-0 border-b border-brand-100 pb-2"><p className="text-xs font-medium text-brand-500">{label}</p><p className="mt-1 break-words text-sm font-medium text-brand-900">{value}</p></div>)}</div>
 {a.mensaje&&<div className="rounded-lg bg-brand-50 p-3"><p className="text-xs font-semibold text-brand-600">Observaciones de Finanzas</p><p className="mt-1 whitespace-pre-wrap break-words text-sm">{a.mensaje}</p></div>}</div></Card>
 {a.estado==='RECTIFICADA'&&<Alert tone="info" title="Rectificación">El ingreso bancario se conserva; la imputación fue rectificada.</Alert>}{habilitado&&a.estado==='RECIBIDA'?<RevisarOperacionPrepago a={a} onCambio={onCambio}/>:a.estado!=='APLICADA'&&a.estado!=='RECTIFICADA'&&<Alert tone="info" title="Consulta de operación">Una evidencia verificada no modifica por sí sola el saldo. La revisión está disponible únicamente con el flujo monetario habilitado y el permiso correspondiente.</Alert>}</div></Modal>;
}
export function BandejaOperacionesPrepago({revision,onRefresh}:{revision:number;onRefresh:()=>void}) {
 const {can}=useAuth();
 const {datos,error,cargando}=useConsultaPrepago(prepagoBackend.operaciones,revision);
 const [texto,setTexto]=useState('');const [estado,setEstado]=useState('TODOS');const [seleccion,setSeleccion]=useState<OperacionPrepago|null>(null);
 const location=useLocation(),avisoAbierto=useRef('');
 useEffect(()=>{const id=new URLSearchParams(location.search).get('solicitud');if(!id||avisoAbierto.current===location.key||!datos)return;const a=datos.items.find(x=>x.idSolicitud===id);if(a){avisoAbierto.current=location.key;setEstado('TODOS');setTexto(a.codigoSolicitud??a.codigoVenta);setSeleccion(a);}},[location.key,location.search,datos]);
 return <div className="space-y-4"><Indicadores datos={datos}/><Card><CardHeader title="Bandeja de amortizaciones"
 description="Comprobantes recibidos y su estado real. Una amortización solo es aplicada cuando existe una ejecución financiera."
 actions={<Button icon={RefreshCw} disabled={cargando} onClick={()=>{setSeleccion(null);onRefresh();}}>Actualizar</Button>}/>
 <div className="grid gap-3 p-4 sm:grid-cols-2"><SearchInput value={texto} onValueChange={setTexto} placeholder="Buscar código, venta, cliente, proyecto o lote"/>
 <Select aria-label="Estado de amortización" value={estado} onChange={e=>setEstado(e.target.value)}><option value="TODOS">Todos los estados</option>
 {Object.entries(estadosOperacionPrepago).map(([k,v])=><option key={k} value={k}>{v}</option>)}</Select></div>
 {cargando&&<p role="status" className="p-4 text-sm">Consultando comprobantes…</p>}
 {error&&<Alert tone="danger" title="Bandeja no disponible" className="m-4">{error}</Alert>}
 {!cargando&&!error&&datos&&<><TablaOperaciones items={filtrarOperacionesPrepago(datos.items,texto,estado)} onSelect={setSeleccion}/>
 {datos.total>datos.limite&&<p className="p-3 text-xs">Se muestran los {datos.limite} comprobantes más recientes de {datos.total}.</p>}</>}</Card>
 {seleccion&&<DetalleOperacion a={seleccion} onClose={()=>setSeleccion(null)} habilitado={datos?.flujoHabilitado===true&&can('finance.edit')} onCambio={()=>{setSeleccion(null);onRefresh();}}/>}</div>;
}
