import {useEffect,useState} from 'react';
import {FiltrosSeparacion,useFiltrosSeparacion} from './FiltrosSeparacion';
import {crmBackend,type CrmAlertasCuotas} from '../../services/crmBackend';
import {useAuth} from '../../contexts/AuthContext';
import {Card,CardHeader} from '../ui/Card';
import {Table,TH,TR,TD} from '../ui/Table';
import {Pagination} from '../ui/Pagination';
import {moneySeparacion} from './separacionesFinanceFormat';
const PAGE_SIZE=15;
const fecha=(d:string)=>d.split('-').reverse().join('/');
export function CuotasVencidasPanel(){
 const {can}=useAuth();
 const filtros=useFiltrosSeparacion();
 const [buscar,setBuscar]=useState('');const [consulta,setConsulta]=useState('');
 useEffect(()=>{const t=window.setTimeout(()=>{setPagina(1);setConsulta(buscar.trim().slice(0,120));},350);return()=>window.clearTimeout(t);},[buscar]);
 const permitido=can('finance.view');
 const [datos,setDatos]=useState<CrmAlertasCuotas|null>(null);
 const [pagina,setPagina]=useState(1);
 const [revision,setRevision]=useState(0);
 const [cargando,setCargando]=useState(true);
 const [error,setError]=useState('');
 useEffect(()=>{
  if(!permitido||filtros.invalido){setDatos(null);setError('');setCargando(false);return;}
  let vivo=true;setCargando(true);setError('');
  void crmBackend.listarCuotasVencidasFinanzas({pagina,tamano:PAGE_SIZE,busqueda:consulta,idProyecto:filtros.proyecto||undefined,metodo:filtros.metodo,desde:filtros.desde||undefined,hasta:filtros.hasta||undefined,idCuenta:filtros.cuenta||undefined}).then(r=>{
   if(vivo){filtros.setProyectos(r.proyectos??[]);filtros.setCuentas(r.cuentasFiltro??[]);setDatos(r);if(pagina>Math.max(1,r.paginas))setPagina(Math.max(1,r.paginas));}
  }).catch(e=>{if(vivo){setDatos(null);setError(e instanceof Error?e.message:'No se pudieron consultar cuotas vencidas.');}}).finally(()=>{if(vivo)setCargando(false);});
  return()=>{vivo=false;};
 },[permitido,pagina,revision,consulta,filtros.proyecto,filtros.metodo,filtros.desde,filtros.hasta,filtros.cuenta,filtros.invalido]);
 useEffect(()=>{if(!permitido)return;const actualizar=()=>setRevision(n=>n+1);window.addEventListener('focus',actualizar);const timer=window.setInterval(()=>{if(document.visibilityState==='visible')actualizar();},30000);return()=>{window.removeEventListener('focus',actualizar);window.clearInterval(timer);};},[permitido]);
 return <Card>
  <CardHeader title="Cuotas vencidas" description="Cuotas exigibles con saldo confirmado pendiente y fecha de vencimiento anterior a hoy."/>
  {!permitido?<p className="p-4 text-sm text-brand-600">Esta consulta requiere acceso a Finanzas.</p>:<>
   <div className="p-4"><FiltrosSeparacion f={filtros} mostrarCuenta fechaLabel="Vencimiento" search={buscar} onSearchChange={setBuscar} searchLabel="Buscar cuotas vencidas" placeholder="Cliente, venta, proyecto o lote…" onChange={()=>setPagina(1)} onReset={()=>{setBuscar('');setConsulta('');setPagina(1);setRevision(n=>n+1);}}/></div>
   {datos&&!cargando&&!error&&<div className="flex flex-wrap gap-6 border-b border-brand-100 px-5 py-3 text-sm text-brand-600"><span>Cuotas vencidas: <strong className="text-brand-900">{datos.vencidas}</strong></span><span>Saldo vencido: <strong className="text-brand-900">{moneySeparacion(datos.montoVencido)}</strong></span></div>}
   {cargando?<p className="p-5 text-sm text-brand-500">Consultando cuotas…</p>:error?<p role="alert" className="p-5 text-sm text-rose-700">{error}</p>:filtros.invalido?null:!datos?.items.length?<p className="p-5 text-sm text-brand-500">No hay cuotas vencidas con saldo pendiente.</p>:<>
    <Table showOverflowHint={false} columnWidths={[120,185,175,220,80,132,162,175,125,125,145]} head={<>
     <TH>Vencimiento</TH><TH>Cliente</TH><TH>Venta</TH><TH>Proyecto / lote</TH>
     <TH align="center">Cuota</TH><TH align="center">Días de mora</TH>
     <TH>Método asociado</TH><TH>Cuenta receptora</TH>
     <TH align="right">Importe</TH><TH align="right">Abonado</TH><TH align="right">Saldo vencido</TH>
    </>}>
     {datos.items.map(c=><TR key={c.idCuota} className="hover:bg-brand-50/40">
      <TD className="whitespace-nowrap tabular-nums">{fecha(c.fechaVencimiento)}</TD>
      <TD className="break-words font-semibold leading-relaxed text-brand-900">{c.comprador||'Sin titular identificado'}</TD>
      <TD className="whitespace-nowrap text-xs font-medium">{c.codigoVenta}</TD>
      <TD className="break-words leading-relaxed">{c.proyecto??'—'}<p className="mt-0.5 text-xs text-brand-500">{c.lote??'—'}</p></TD>
      <TD align="center" className="font-medium tabular-nums">{c.numeroCuota}</TD>
      <TD align="center"><span className="inline-flex min-w-[72px] items-center justify-center whitespace-nowrap rounded-full bg-rose-50 px-2.5 py-1 text-xs font-medium tabular-nums text-rose-700">{c.diasMora} días</span></TD>
      <TD className="break-words leading-relaxed">{c.metodosPago??'Sin cobro asociado'}</TD>
      <TD className="break-words leading-relaxed">{c.cuentaReceptora??'Sin cuenta registrada'}</TD>
      <TD align="right" className="whitespace-nowrap tabular-nums">{moneySeparacion(c.montoCuota)}</TD>
      <TD align="right" className="whitespace-nowrap tabular-nums">{moneySeparacion(c.abonadoConfirmado)}</TD>
      <TD align="right" className="whitespace-nowrap font-semibold tabular-nums text-rose-700">{moneySeparacion(c.saldoCuota)}</TD>
     </TR>)}
    </Table>
    <Pagination page={pagina} pageSize={PAGE_SIZE} total={datos.total} onPageChange={setPagina}/>
   </>}
  </>}
 </Card>;
}
