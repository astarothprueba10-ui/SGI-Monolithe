import {useCallback,useState} from 'react';
import {Card,CardHeader} from '../ui/Card';
import {Button} from '../ui/Button';
import {SearchInput} from '../ui/Field';
import {Alert,EmptyState} from '../ui/Feedback';
import {Table,TH,TD,TR} from '../ui/Table';
import {Pagination} from '../ui/Pagination';
import {prepagoBackend} from '../../services/prepagoBackend';
import {useConsultaPrepago} from '../../hooks/useConsultaPrepago';
import {estadosAtencion,modalidadesPrepago,importePrepago} from '../../types/prepago';
export function HistorialAtencionesPrepago({revision}:{revision:number}) {
 const [abierto,setAbierto]=useState(false);
 return <Card><CardHeader title="Historial de atenciones cerradas" description="Solicitudes atendidas o canceladas; no son pagos."
 actions={<Button aria-expanded={abierto} onClick={()=>setAbierto(v=>!v)}>{abierto?'Cerrar':'Ver historial'}</Button>}/>
 {abierto&&<Historial revision={revision}/>}</Card>;
}
function Historial({revision}:{revision:number}) {
 const [pagina,setPagina]=useState(1);
 const [texto,setTexto]=useState('');
 const [busqueda,setBusqueda]=useState('');
 const consultar=useCallback((signal:AbortSignal)=>prepagoBackend.historial(pagina,busqueda,signal),[pagina,busqueda]);
 const {datos,error,cargando}=useConsultaPrepago(consultar,revision);
 return <><form className="flex flex-wrap gap-2 p-4" onSubmit={e=>{e.preventDefault();setPagina(1);setBusqueda(texto.trim().slice(0,120));}}>
 <SearchInput value={texto} onValueChange={setTexto} placeholder="Buscar código de venta o UUID"/><Button type="submit">Buscar</Button></form>
 {cargando&&<p role="status" className="p-4 text-sm">Consultando historial…</p>}
 {error&&<Alert tone="danger" title="Historial no disponible">{error}</Alert>}
 {datos&&<>{datos.items.length?<Table head={<><TH>Venta</TH><TH>Modalidad</TH><TH>Estado</TH><TH>Monto referencial</TH><TH>Mensaje</TH><TH>Actualizado</TH></>}>
 {datos.items.map(a=><TR key={a.idSolicitud}><TD>{a.codigoVenta}</TD><TD>{modalidadesPrepago[a.modalidad]}</TD><TD>{estadosAtencion[a.estado]}</TD>
 <TD>{importePrepago(a.montoReferencial)}</TD><TD>{a.mensajeFinanzas??'—'}</TD><TD>{new Date(a.actualizadoEn).toLocaleDateString('es-PE',{timeZone:'America/Lima'})}</TD></TR>)}</Table>:
 <EmptyState title="Sin atenciones cerradas"/>}<Pagination page={pagina} pageSize={20} total={datos.total} onPageChange={setPagina}/></>}</>;
}
