import {useEffect,useState} from 'react';
import {CalendarDays,Download,FileClock,RefreshCw} from 'lucide-react';
import {toast} from 'sonner';
import {
  Document as PdfDocument, Page as PdfPage, Text as PdfText,
  View as PdfView, StyleSheet, pdf
} from '@react-pdf/renderer';
import {crmBackend,type CrmCronogramaVenta,type CrmSaldoVenta} from '../../services/crmBackend';
import {SaldoFinancieroVentaPanel} from './SaldoFinancieroVentaPanel';
import {conciliarCierre,etiquetaExtraordinaria} from '../../utils/cierreFinanciamiento';

const formatoSoles=(v:number)=>'S/ '+Number(v||0).toLocaleString('es-PE',{minimumFractionDigits:2,maximumFractionDigits:2});
const fecha=(v?:string|null)=>{
 if(!v)return '—';
 const d=new Date(v.slice(0,10)+'T12:00:00Z');
 return Number.isNaN(d.getTime())?v:new Intl.DateTimeFormat('es-PE',{
   timeZone:'UTC',day:'2-digit',month:'2-digit',year:'numeric'
 }).format(d);
};
const p=StyleSheet.create({
 page:{padding:34,fontFamily:'Helvetica',fontSize:9,color:'#17314B'},
 title:{fontSize:17,fontFamily:'Helvetica-Bold',marginBottom:7},
 subtitle:{fontSize:10,color:'#506986',marginBottom:5},
 band:{backgroundColor:'#EAF2FA',padding:12,borderRadius:5,marginVertical:12},
 row:{display:'flex',flexDirection:'row',borderBottomWidth:0.5,borderBottomColor:'#E3EAF1',paddingVertical:7},
 head:{backgroundColor:'#17314B',color:'#FFFFFF',fontFamily:'Helvetica-Bold',paddingVertical:10},
 cellN:{width:'7%',paddingHorizontal:3},cellDate:{width:'15%',paddingHorizontal:3},
 cellAmount:{width:'13%',paddingHorizontal:3,textAlign:'right'},cellStatus:{width:'13%',paddingHorizontal:3,textAlign:'right'},
 footer:{position:'absolute',bottom:22,left:34,right:34,fontSize:8,color:'#60718A'},
 warn:{fontSize:8,color:'#935116',marginTop:6}
});
function CronogramaDocumento({datos}:{datos:CrmCronogramaVenta}) {
 const cierre=datos.prepago?.cierreLiquidacion;
 const conciliacion=cierre?conciliarCierre(cierre):null;
 return <PdfDocument title={`MONOLITHE - Cronograma ${datos.codigoVenta}`}
   author="SGI MONOLITHE" subject="Cronograma comercial de la venta">
  <PdfPage size="A4" style={p.page} wrap>
    <PdfText style={p.title}>SGI MONOLITHE</PdfText>
    <PdfText style={p.subtitle}>Cronograma de financiamiento - {datos.codigoVenta}</PdfText>
    <PdfView style={p.band}>
      <PdfText>Plan: {datos.codigoPlan??'Sin código'}  |  Cuotas: {datos.numeroCuotas??datos.items.length}</PdfText>
      <PdfText>Tipo: {datos.prepago?.cierreLiquidacion?'Financiamiento liquidado':datos.tipoCronograma==='PROYECTADO'?'Proyección no exigible':'Cronograma registrado'}</PdfText>
      <PdfText>Primera fecha prevista: {fecha(datos.items[0]?.fechaVencimiento??datos.fechaPrimeraCuota)}</PdfText>
    </PdfView>
    <PdfView style={[p.row,p.head]} fixed>
      <PdfText style={p.cellN}>N.º</PdfText>
      <PdfText style={p.cellDate}>Vencimiento</PdfText>
      <PdfText style={p.cellAmount}>Capital</PdfText>
      <PdfText style={p.cellAmount}>Interés</PdfText>
      <PdfText style={p.cellAmount}>Cuota</PdfText>
      <PdfText style={p.cellAmount}>{cierre?'Cubierto':'Abonado'}</PdfText>
      <PdfText style={p.cellAmount}>Saldo</PdfText>
      <PdfText style={p.cellStatus}>Estado</PdfText>
    </PdfView>
    {datos.items.map(item=><PdfView key={item.numero} style={p.row} wrap={false}>
      <PdfText style={p.cellN}>{item.numero}</PdfText>
      <PdfText style={p.cellDate}>{fecha(item.fechaVencimiento)}</PdfText>
      <PdfText style={p.cellAmount}>{formatoSoles(item.capital)}</PdfText>
      <PdfText style={p.cellAmount}>{formatoSoles(item.interes)}</PdfText>
      <PdfText style={p.cellAmount}>{formatoSoles(item.cuota)}</PdfText>
      <PdfText style={p.cellAmount}>
        {cierre&&item.estado==='LIQUIDADA'?formatoSoles(item.capital):item.abonadoConfirmado===undefined?'—':formatoSoles(item.abonadoConfirmado)}
      </PdfText>
      <PdfText style={p.cellAmount}>
        {item.saldoCuota===undefined?'—':formatoSoles(item.saldoCuota)}
      </PdfText>
      <PdfText style={p.cellStatus}>
        {item.estado.replace(/_/g,' ')}{item.cuotaAtrasada?' (atrasada)':''}
      </PdfText>
    </PdfView>)}
    {conciliacion?.valida&&conciliacion.amortizaciones.map(op=><PdfView key={op.codigoPago} style={p.row} wrap={false}>
      <PdfText style={p.cellN}>Extra</PdfText><PdfText style={p.cellDate}>{fecha(op.fecha)}</PdfText>
      <PdfText style={p.cellAmount}>{formatoSoles(op.capital)}</PdfText><PdfText style={p.cellAmount}>{formatoSoles(op.interes)}</PdfText>
      <PdfText style={p.cellAmount}>{formatoSoles(op.importe)}</PdfText><PdfText style={p.cellAmount}>{formatoSoles(op.importe)}</PdfText>
      <PdfText style={p.cellAmount}>{formatoSoles(0)}</PdfText><PdfText style={p.cellStatus}>APLICADA</PdfText>
    </PdfView>)}
    {conciliacion?.valida?<PdfView style={p.band}>
      <PdfText>Capital financiado: {formatoSoles(conciliacion.capital)}</PdfText>
      <PdfText>Intereses pagados: {formatoSoles(conciliacion.intereses)}</PdfText>
      <PdfText>Total definitivo del financiamiento: {formatoSoles(conciliacion.total)}</PdfText>
      <PdfText>Saldo pendiente: {formatoSoles(0)}</PdfText>
      <PdfText>Las cuotas liquidadas muestran capital cubierto por un único pago, no abonos individuales. Las filas Extra son amortizaciones aplicadas.</PdfText>
      <PdfText>Pagos ordinarios a cuotas: {formatoSoles(cierre!.aplicadoCuotas)}</PdfText>
      {conciliacion.operaciones.map(op=><PdfText key={op.codigoPago}>{fecha(op.fecha)} · {op.codigoPago} · {etiquetaExtraordinaria(op.modalidad)} · {formatoSoles(op.importe)}</PdfText>)}
      <PdfText>Total de ingresos del financiamiento: {formatoSoles(conciliacion.total)}</PdfText>
      {cierre?.totalPropiedad!=null&&<PdfText>Total pagado por la propiedad: {formatoSoles(cierre.totalPropiedad)}</PdfText>}
    </PdfView>:<PdfView style={p.band}>
      <PdfText>Capital de las cuotas: {formatoSoles(datos.items.reduce((s,x)=>s+Math.round(x.capital*100),0)/100)}</PdfText>
      <PdfText>Intereses de las cuotas: {formatoSoles(datos.items.reduce((s,x)=>s+Math.round(x.interes*100),0)/100)}</PdfText>
      <PdfText>Total de cuotas: {formatoSoles(datos.items.reduce((s,x)=>s+Math.round(x.cuota*100),0)/100)}</PdfText>
      {datos.prepago?.cierreLiquidacion&&<PdfText>Amortización previa: {formatoSoles(datos.prepago.cierreLiquidacion.amortizacionConfirmada)} · Liquidación: {formatoSoles(datos.prepago.cierreLiquidacion.liquidacionConfirmada)} · Total definitivo: {formatoSoles(datos.prepago.cierreLiquidacion.totalFinanciamiento)}. Las cuotas liquidadas no son pagos individuales.</PdfText>}
      {cierre&&<PdfText style={p.warn}>No se pudo verificar el desglose de pagos extraordinarios. Los subtotales de cuotas no incluyen las amortizaciones previas.</PdfText>}
      {datos.tipoCronograma==='REGISTRADO'&&
        <PdfText>Saldo vencido: {formatoSoles(datos.montoVencido??0)} · Cuotas atrasadas: {datos.cuotasAtrasadas??0}</PdfText>}
    </PdfView>}
    {datos.tipoCronograma==='PROYECTADO'&&
      <PdfText style={p.warn}>{datos.advertencia??'Proyección sujeta a aprobación contractual.'}</PdfText>}
    {!!datos.estadosDiferentesRegistro&&
      <PdfText style={p.warn}>Estado calculado desde pagos confirmados; existen diferencias con el registro histórico.</PdfText>}
    <PdfText style={p.footer} fixed>
      Documento informativo de SGI MONOLITHE. Fecha de consulta: {fecha(new Date().toISOString())}.
      {' '}No constituye constancia de pago.
    </PdfText>
  </PdfPage>
 </PdfDocument>;
}
export function CronogramaVentaPanel({idVenta}:{idVenta:number}) {
 const [datos,setDatos]=useState<CrmCronogramaVenta|null>(null);
 const [saldo,setSaldo]=useState<CrmSaldoVenta|null>(null);
 const [cargando,setCargando]=useState(true);
 const [error,setError]=useState<string|null>(null);
 const [generando,setGenerando]=useState(false);
 const [version,setVersion]=useState(0);
 useEffect(()=>{
  let activo=true;setCargando(true);setError(null);setDatos(null);setSaldo(null);
  void Promise.all([crmBackend.obtenerCronogramaVenta(idVenta),crmBackend.obtenerSaldoVenta(idVenta)])
    .then(([d,fin])=>{if(activo){setDatos(d);setSaldo(fin);}})
    .catch(e=>{if(activo)setError(e instanceof Error?e.message:'Error al consultar el plan.');})
    .finally(()=>{if(activo)setCargando(false);});
  return ()=>{activo=false};
 },[idVenta,version]);
 const cierre=datos?.prepago?.cierreLiquidacion;
 const conciliacion=cierre?conciliarCierre(cierre):null;
 const totales=datos?.items.reduce((a,x)=>({
   capital:a.capital+Math.round(x.capital*100),
   interes:a.interes+Math.round(x.interes*100),
   cuota:a.cuota+Math.round(x.cuota*100)
 }),{capital:0,interes:0,cuota:0})??{capital:0,interes:0,cuota:0};
 const diferenciaCapital=!datos?.prepago?.cierreLiquidacion&&datos?.tipoCronograma==='REGISTRADO'
   &&datos.capitalFinanciado!=null
   ? Math.round(datos.capitalFinanciado*100)-totales.capital
   : 0;
 const descargar=async()=>{
  if(!datos?.items.length||generando)return;
  setGenerando(true);
  try{
   const blob=await pdf(<CronogramaDocumento datos={datos}/>).toBlob();
   const url=URL.createObjectURL(blob);
   const a=document.createElement('a');
   a.href=url;
   a.download=`MONOLITHE_Cronograma_${datos.codigoVenta.replace(/[^A-Za-z0-9_-]/g,'_')}.pdf`;
   document.body.appendChild(a);a.click();a.remove();
   window.setTimeout(()=>URL.revokeObjectURL(url),10000);
  }catch(e:unknown){
   toast.error('No se pudo generar el PDF',{
     description:e instanceof Error?e.message:'Error de generación de archivo.'
   });
  }finally{setGenerando(false);}
 };
 return <section className="rounded-xl border border-brand-100 bg-white p-3 shadow-sm sm:p-5">
   <div className="flex flex-wrap items-start justify-between gap-3">
     <div>
       <h3 className="flex items-center gap-2 text-sm font-bold text-brand-900">
         <span className="rounded-lg bg-blue-50 p-2 text-blue-700"><CalendarDays className="h-4 w-4"/></span>
         Cronograma y fechas de pago
       </h3>
       <p className="mt-1 text-xs text-brand-500">Plan, saldo y cronograma de esta operación, sin mezclar otras ventas.</p>
     </div>
     <div className="flex flex-wrap gap-2"><button type="button" onClick={()=>setVersion(v=>v+1)} disabled={cargando} className="inline-flex items-center gap-2 rounded-lg border border-brand-200 px-3 py-2 text-xs font-semibold text-brand-800 disabled:opacity-40"><RefreshCw className="h-4 w-4"/>Actualizar</button>
     <button type="button" onClick={()=>void descargar()}
       disabled={cargando||generando||!datos?.items.length}
       className="inline-flex items-center gap-2 rounded-lg border border-brand-200 px-3 py-2 text-xs font-semibold text-brand-800 hover:bg-brand-50 disabled:opacity-40">
       <Download className="h-4 w-4"/>{generando?'Generando PDF…':'Descargar PDF'}
     </button></div>
   </div>
   {!cargando&&!error&&datos&&saldo&&<SaldoFinancieroVentaPanel saldo={saldo} cronograma={datos} idVenta={idVenta}/>}
   {cargando?<p className="py-6 text-xs text-brand-500">Consultando cuotas y fechas…</p>:
    error?<div className="mt-3 rounded-lg border border-rose-200 bg-rose-50 p-3 text-xs text-rose-700">
      {error}<button className="ml-2 underline" onClick={()=>setVersion(v=>v+1)}>Reintentar</button></div>:
    !datos?.items.length?<div className="mt-3 flex items-center gap-2 rounded-lg bg-brand-50 p-4 text-xs text-brand-500">
       <FileClock className="h-5 w-5 shrink-0"/>Todavía no se han generado cuotas y fechas para esta operación.
     </div>:
    <>
      {datos.fuenteEstados==='HISTORICO_NO_EXIGIBLE'&&<p className="mt-3 rounded-lg border border-slate-200 bg-slate-50 p-3 text-xs text-slate-800">
        Plan cerrado: los importes y estados visibles pertenecen al historial
        y no representan cuotas actualmente exigibles.
      </p>}
      {cierre&&<p className="mt-4 rounded-lg bg-sky-50 p-3 text-xs text-sky-900">Las cuotas liquidadas muestran el capital cubierto mediante el pago {cierre.codigoPagoLiquidacion}, no pagos individuales. Las amortizaciones previas aparecen como operaciones adicionales, sin incrementar el número de cuotas.</p>}
      {cierre&&!conciliacion?.valida&&<p role="alert" className="mt-3 rounded-lg bg-amber-50 p-3 text-xs text-amber-900">No fue posible conciliar el detalle de las operaciones extraordinarias. El total de las cuotas no debe interpretarse como el total pagado.</p>}
      {!!datos.estadosDiferentesRegistro&&<p role="alert"
        className="mt-3 rounded-lg border border-amber-200 bg-amber-50 p-3 text-xs text-amber-900">
        Hay {datos.estadosDiferentesRegistro} cuotas cuyo estado almacenado difiere del
        calculado con pagos confirmados. Se conserva el historial para conciliación.
      </p>}
      {datos.tipoCronograma==='PROYECTADO'&&<p className="mt-3 rounded-lg border border-amber-200 bg-amber-50 p-3 text-xs text-amber-900">
        <strong>Proyección orientativa:</strong> {datos.advertencia??'Los importes definitivos requieren la formalización del contrato.'}
      </p>}
      <div className="mt-4 max-w-full overflow-x-auto rounded-lg border border-brand-100" tabIndex={0}>
       <table className="w-full min-w-[860px] text-left text-xs">
        <thead className="bg-slate-100 text-brand-700">
         <tr>{['N.º / concepto','Fecha','Capital','Interés','Importe',cierre?'Cubierto':'Abonado','Saldo','Estado'].map(h=>
           <th key={h} className="whitespace-nowrap px-3 py-3 font-bold">{h}</th>)}</tr>
        </thead>
        <tbody className="divide-y divide-brand-100">
         {datos.items.map(c=><tr key={c.numero} className="hover:bg-brand-50/50">
          <td className="px-3 py-2.5 font-semibold">{c.numero}</td>
          <td className="whitespace-nowrap px-3 py-2.5">{fecha(c.fechaVencimiento)}</td>
          <td className="whitespace-nowrap px-3 py-2.5">{formatoSoles(c.capital)}</td>
          <td className="whitespace-nowrap px-3 py-2.5">{formatoSoles(c.interes)}</td>
          <td className="whitespace-nowrap px-3 py-2.5 font-semibold">{formatoSoles(c.cuota)}</td>
          <td className="whitespace-nowrap px-3 py-2.5 tabular-nums">
            {cierre&&c.estado==='LIQUIDADA'?<>{formatoSoles(c.capital)}<span className="block text-[10px] text-sky-700">Por liquidación</span></>:c.abonadoConfirmado===undefined?'—':formatoSoles(c.abonadoConfirmado)}
          </td>
          <td className="whitespace-nowrap px-3 py-2.5 font-semibold tabular-nums">
            {c.saldoCuota===undefined?'—':formatoSoles(c.saldoCuota)}
          </td>
          <td className="whitespace-nowrap px-3 py-2.5">
            <span className={
              c.estado==='PAGADA'?'font-semibold text-green-700':
              c.estado==='LIQUIDADA'?'font-semibold text-blue-700':
              c.estado==='VENCIDA'?'font-semibold text-rose-700':
              c.estado==='PARCIAL'?'font-semibold text-amber-800':'text-brand-600'
            }>{c.estado.replace(/_/g,' ')}</span>
            {c.cuotaAtrasada&&
              <span className="ml-1 font-semibold text-rose-700">
                · {c.diasMora??0} d. atraso
              </span>}
            {c.proxima7Dias&&<span className="ml-1 text-amber-700">· Próxima</span>}
            {c.estadoDifiereRegistro&&<span title="Difiere del estado registrado" className="ml-1 text-amber-700">*</span>}
          </td>
         </tr>)}
         {conciliacion?.valida&&conciliacion.amortizaciones.map(op=><tr key={op.codigoPago} className="bg-sky-50/60">
           <td className="px-3 py-2.5 font-semibold">{etiquetaExtraordinaria(op.modalidad)}<span className="block text-[10px] text-brand-500">{op.codigoPago} · No es cuota</span></td>
           <td className="whitespace-nowrap px-3 py-2.5">{fecha(op.fecha)}</td>
           <td className="whitespace-nowrap px-3 py-2.5">{formatoSoles(op.capital)}</td>
           <td className="whitespace-nowrap px-3 py-2.5">{formatoSoles(op.interes)}</td>
           <td className="whitespace-nowrap px-3 py-2.5 font-semibold">{formatoSoles(op.importe)}</td>
           <td className="whitespace-nowrap px-3 py-2.5">{formatoSoles(op.importe)}</td>
           <td className="whitespace-nowrap px-3 py-2.5">{formatoSoles(0)}</td>
           <td className="px-3 py-2.5 font-semibold text-emerald-700">APLICADA</td>
         </tr>)}
        </tbody>
        {conciliacion?.valida&&<tfoot className="border-t border-brand-200 bg-brand-50 font-semibold text-brand-900"><tr>
          <td colSpan={2} className="px-3 py-3">Total definitivo</td>
          <td className="whitespace-nowrap px-3 py-3">{formatoSoles(conciliacion.capital)}</td>
          <td className="whitespace-nowrap px-3 py-3">{formatoSoles(conciliacion.intereses)}</td>
          <td className="whitespace-nowrap px-3 py-3">{formatoSoles(conciliacion.total)}</td>
          <td className="whitespace-nowrap px-3 py-3">{formatoSoles(conciliacion.total)}</td>
          <td className="whitespace-nowrap px-3 py-3">{formatoSoles(0)}</td><td/>
        </tr></tfoot>}
       </table>
      </div>
      {conciliacion?.valida&&cierre?<div className="mt-4 rounded-xl border border-brand-100 p-4">
        <h4 className="text-sm font-semibold text-brand-900">Conciliación de pagos confirmados</h4>
        <p className="mt-1 text-xs text-brand-500">Este desglose acredita el ingreso real. La liquidación ya cubre las cuotas liquidadas de arriba y no vuelve a sumarse al cronograma.</p>
        <div className="mt-3 space-y-2 text-xs">
          <div className="flex justify-between gap-3"><span>Pagos ordinarios a cuotas ({cierre.cuotasPagadas})</span><strong>{formatoSoles(cierre.aplicadoCuotas)}</strong></div>
          {conciliacion.operaciones.map(op=><div key={op.codigoPago} className="flex justify-between gap-3 border-t border-brand-100 pt-2"><span>{etiquetaExtraordinaria(op.modalidad)}<span className="block text-[11px] text-brand-500">{op.codigoPago} · {fecha(op.fecha)}</span></span><strong>{formatoSoles(op.importe)}</strong></div>)}
          <div className="flex justify-between gap-3 border-t border-brand-200 pt-2 font-bold"><span>Total del financiamiento</span><span>{formatoSoles(conciliacion.total)}</span></div>
        </div>
      </div>:<div className="mt-3 grid gap-2 rounded-lg bg-brand-50 p-3 text-xs text-brand-700 sm:grid-cols-3">
        <div><span className="block text-brand-500">Capital de las cuotas</span>
          <strong className="tabular-nums">{formatoSoles(totales.capital/100)}</strong></div>
        <div><span className="block text-brand-500">Intereses de las cuotas</span>
          <strong className="tabular-nums">{formatoSoles(totales.interes/100)}</strong></div>
        <div><span className="block text-brand-500">Total del cronograma</span>
          <strong className="tabular-nums">{formatoSoles(totales.cuota/100)}</strong></div>
      </div>}
      {diferenciaCapital!==0&&
        <p role="alert" className="mt-3 rounded-lg border border-amber-200 bg-amber-50 p-3 text-xs text-amber-900">
          Diferencia histórica de {formatoSoles(Math.abs(diferenciaCapital)/100)}
          {' '}entre el capital pactado y las cuotas registradas. Requiere revisión de Finanzas;
          no se modifica automáticamente el contrato.
        </p>}
      <p className="mt-3 flex items-center gap-2 text-[11px] text-brand-500">
        <RefreshCw className="h-3.5 w-3.5"/>La información se actualiza desde el plan autorizado.
      </p>
    </>}
 </section>;
}
