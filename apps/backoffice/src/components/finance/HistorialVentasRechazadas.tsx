import {useEffect,useState} from 'react';
import {crmBackend,type CrmHistorialFinanciero} from '../../services/crmBackend';
import {Card,CardHeader} from '../ui/Card';
import {SearchInput} from '../ui/Field';
import {Button} from '../ui/Button';
import {ChevronLeftIcon,ChevronRightIcon} from 'lucide-react';
import {formatSoles} from '../../utils/financeMoney';
export function HistorialVentasRechazadas({revision}:{revision:number}){
 const [buscar,setBuscar]=useState(''),[consulta,setConsulta]=useState(''),[pagina,setPagina]=useState(1);
 const [datos,setDatos]=useState<CrmHistorialFinanciero|null>(null),[error,setError]=useState(''),[cargando,setCargando]=useState(true);
 useEffect(()=>{const t=window.setTimeout(()=>{setConsulta(buscar.trim());setPagina(1)},300);return()=>window.clearTimeout(t)},[buscar]);
 useEffect(()=>{let activo=true;setCargando(true);setError('');void crmBackend.listarHistorialFinanciero({busqueda:consulta,concepto:'RECHAZOS_VENTA',estado:'RECHAZADO',moneda:'PEN',direccion:'INGRESO',pagina,tamano:15}).then(r=>{if(activo)setDatos(r)}).catch(()=>{if(activo){setDatos(null);setError('No se pudo consultar el historial de ventas rechazadas.')}}).finally(()=>{if(activo)setCargando(false)});return()=>{activo=false}},[consulta,pagina,revision]);
 return <Card><CardHeader title="Ventas rechazadas" description="Historial definitivo. No forma parte de los cobros pendientes ni de los ingresos confirmados."/>
 <div className="p-4"><SearchInput value={buscar} onValueChange={setBuscar} placeholder="Venta, cliente, proyecto o lote..." className="max-w-md"/></div>
 {cargando?<p className="p-4 text-sm text-brand-500">Consultando historial…</p>:error?<p role="alert" className="p-4 text-sm text-rose-700">{error}</p>:!datos?.items.length?<p className="p-4 text-sm text-brand-500">No hay ventas rechazadas para esta búsqueda.</p>:<><div className="overflow-x-auto"><table className="w-full text-left text-xs"><thead className="bg-brand-50 text-brand-600"><tr>{['Fecha rechazo','Venta / cliente','Proyecto / lote','Importe rechazado','Estado','Motivo'].map(x=><th className="p-3 font-semibold" key={x}>{x}</th>)}</tr></thead><tbody>{datos.items.map(x=><tr className="border-t border-brand-100" key={x.claveFila}><td className="p-3 whitespace-nowrap">{x.fechaOrdenDia?x.fechaOrdenDia.split('-').reverse().join('/'):''}</td><td className="p-3"><strong>{x.venta??x.codigo}</strong><p className="text-brand-500">{x.cliente}</p></td><td className="p-3">{x.proyecto}<p className="text-brand-500">{x.lote}</p></td><td className="p-3 whitespace-nowrap font-semibold">{formatSoles(Number(x.monto))}</td><td className="p-3"><span className="rounded-full bg-rose-50 px-2 py-1 font-semibold text-rose-700">Rechazada</span></td><td className="p-3 max-w-xs break-words">{x.motivoRechazo??'Consulte el expediente'}</td></tr>)}</tbody></table></div><div className="flex items-center justify-between gap-2 p-4 text-xs text-brand-600"><span>{datos.total} registros · Página {pagina} de {datos.paginas}</span><div className="flex gap-2"><Button size="sm" variant="secondary" icon={ChevronLeftIcon} disabled={pagina<=1} onClick={()=>setPagina(n=>n-1)}>Anterior</Button><Button size="sm" variant="secondary" icon={ChevronRightIcon} disabled={pagina>=datos.paginas} onClick={()=>setPagina(n=>n+1)}>Siguiente</Button></div></div></>}
 </Card>;
}
