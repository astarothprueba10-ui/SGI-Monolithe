import ExcelJS from 'exceljs';
import {crmBackend,type CrmHistorialCobro,type CrmHistorialFinanciero} from '../services/crmBackend';
export type AlcanceFinanzas='movimientos'|'ingresos'|'egresos';
const safe=(v:unknown)=>{const s=String(v??'');return /^[\s]*[=+\-@\t\r]/.test(s)?"'"+s:s;};
const fmt='#,##0.00;[Red](#,##0.00)';
const fecha=(v:string|null|undefined)=>v?new Date(v).toLocaleString('es-PE',{timeZone:'America/Lima'}):'';
const conceptos:Record<string,string>={SEPARACION:'Separación',INICIAL:'Inicial',CUOTA:'Cuota',CONTADO:'Contado',AMORTIZACION_CUOTA:'Amortización · Reducir cuota',AMORTIZACION_PLAZO:'Amortización · Reducir plazo',LIQUIDACION_ANTICIPADA:'Liquidación anticipada',FINANCIAMIENTO:'Financiamiento',VENTA:'Venta',DEVOLUCION_ANULACION:'Devolución por anulación',EGRESO_LIQ_ASESOR:'Liquidación de asesores',INGRESO_RECUP_COMISION:'Recuperación de comisiones'};
const estados:Record<string,string>={CONFIRMADO:'Confirmado',REGISTRADO:'En revisión / pendiente',ANULADO:'Sin efecto',RECHAZADO:'Rechazado',SIN_EFECTO:'Sin efecto',DEVUELTO:'Devuelto',DEVUELTO_PARCIAL:'Devuelto parcialmente',RETENIDO:'Retenido',LIQUIDACION_ASOCIADA:'Liquidación asociada'};
type Fila=(string|number)[];
export async function exportarFinanzas(alcance:AlcanceFinanzas,desde:string,hasta:string,monedas:string[],progreso?:(s:string)=>void){
 const wb=new ExcelJS.Workbook();wb.creator='MONOLITHE | Finanzas';
 const dir=alcance==='ingresos'?'INGRESO':alcance==='egresos'?'EGRESO':'TODOS';
 const titulo=alcance==='movimientos'?'Historial financiero':alcance==='ingresos'?'Ingresos':'Egresos';
 const indice=wb.addWorksheet('Índice');
 function hoja(nombre:string,headers:string[],filas:Fila[],anchos:number[],numeros:number[]=[]){
  const ws=wb.addWorksheet(nombre);ws.views=[{state:'frozen',ySplit:5}];
  ws.mergeCells(1,1,1,headers.length);ws.getCell('A1').value='MONOLITHE | FINANZAS — '+nombre;ws.getCell('A1').font={bold:true,size:16,color:{argb:'FFFFFFFF'}};ws.getCell('A1').fill={type:'pattern',pattern:'solid',fgColor:{argb:'FF142D49'}};ws.getRow(1).height=30;
  ws.mergeCells(2,1,2,headers.length);ws.getCell('A2').value=titulo+' | '+desde+' al '+hasta+' | Lima';
  ws.mergeCells(3,1,3,headers.length);ws.getCell('A3').value={text:'Volver al índice',hyperlink:"#'Índice'!A1"};ws.getCell('A3').font={color:{argb:'FF2563EB'},underline:true};
  ws.getRow(5).values=headers;ws.getRow(5).eachCell(c=>{c.font={bold:true,color:{argb:'FFFFFFFF'}};c.fill={type:'pattern',pattern:'solid',fgColor:{argb:'FF142D49'}};c.alignment={wrapText:true,vertical:'middle'};});ws.getRow(5).height=28;
  filas.forEach((f,i)=>{const row=ws.addRow(f.map(v=>typeof v==='number'?v:safe(v)));row.eachCell(c=>{if(i%2===0)c.fill={type:'pattern',pattern:'solid',fgColor:{argb:'FFF0F7FF'}};});numeros.forEach(c=>row.getCell(c).numFmt=fmt);});
  ws.autoFilter={from:{row:5,column:1},to:{row:Math.max(5,5+filas.length),column:headers.length}};anchos.slice(0,headers.length).forEach((w,i)=>{ws.getColumn(i+1).width=w;});
  ws.pageSetup={orientation:'landscape',fitToPage:true,fitToWidth:1,fitToHeight:0};
  return ws;
 }
 for(const moneda of [...new Set(monedas)]){
  const items:CrmHistorialCobro[]=[];let base:CrmHistorialFinanciero|null=null;const claves=new Set<string>();
  for(let pagina=1;pagina<=1000;pagina++){
   progreso?.(moneda+' · página '+pagina);
   const r=await crmBackend.listarHistorialFinanciero({desde,hasta,moneda,direccion:dir,periodo:true,pagina,tamano:100});
   if(!base)base=r;else if(base.total!==r.total||JSON.stringify(base.resumen)!==JSON.stringify(r.resumen))throw Error('Los datos cambiaron durante la exportación. Intenta nuevamente.');
   for(const item of r.items){const clave=item.claveFila??String(item.idPago);if(claves.has(clave))throw Error('Registros duplicados durante la exportación. Revisa el historial.');claves.add(clave);items.push(item);}
   if(pagina>=r.paginas)break;if(pagina===1000)throw Error('El período contiene demasiados registros. Acorta el rango.');
  }
  if(!base||!base.resumen||items.length!==base.total)throw Error('No se obtuvo un reporte completo.');
  const s=base.resumen;
  const resumen:Fila[]=[];
  if(dir!=='EGRESO')resumen.push(['Ingresos confirmados',s.confirmado],['Cobros por revisar',s.registrado],['Pagos rechazados',s.rechazado]);
  if(dir!=='INGRESO')resumen.push(['Egresos confirmados',s.egresos],['Egresos pendientes',s.egresosPendientes],['Devoluciones por anulación',(base.graficos??[]).filter(g=>g.grupo==='egresosFuente'&&g.nombre==='Anulaciones').reduce((n,g)=>n+g.monto,0)]);
  if(dir==='TODOS')resumen.push(['Flujo neto',s.neto]);
  hoja('Resumen '+moneda,['Indicador','Importe '+moneda],resumen,[44,23],[2]);
  const h=dir==='TODOS'?['Período','Ingresos','Egresos','Flujo neto']:['Período',dir==='INGRESO'?'Ingresos':'Egresos'];
  hoja('Evolución '+moneda,h,base.meses.map(m=>dir==='TODOS'?[m.mes,m.confirmado,m.egresos,m.confirmado-m.egresos]:[m.mes,dir==='INGRESO'?m.confirmado:m.egresos]),[23,22,22,22],[2,3,4].slice(0,h.length-1));
  const grupos=dir==='TODOS'?['ingresosProyecto','egresosFuente','ventasProyecto','separacionesProyecto','ingresosCuenta','egresosCuenta']:dir==='INGRESO'?['ingresosProyecto','ventasProyecto','separacionesProyecto','ingresosCuenta']:['egresosFuente','egresosCuenta'];
  const nombres:Record<string,string>={ingresosProyecto:'Ingresos por proyecto',egresosFuente:'Egresos por fuente',ventasProyecto:'Ventas por proyecto',separacionesProyecto:'Separaciones por proyecto',ingresosCuenta:'Ingresos por cuenta',egresosCuenta:'Egresos por cuenta'};
  for(const g of grupos){const filas=(base.graficos??[]).filter(x=>x.grupo===g);const total=filas.reduce((n,x)=>n+x.monto,0);const ws=hoja(nombres[g]+' '+moneda,['Concepto','Importe '+moneda,'Participación'],filas.map(x=>[x.nombre,x.monto,total?x.monto/total:0]),[45,22,20],[2]);ws.getColumn(3).numFmt='0.0%';}
  const headers=['Fecha operación','Fecha confirmación','Código','Persona','Concepto','Proyecto','Lote','Referencia','Método','Cuenta financiera','Moneda','Importe','Estado','Liquidación','Expedientes','Voucher','Motivo rechazo','Fecha de rechazo'];
  const fila=(i:CrmHistorialCobro):Fila=>[fecha(i.fechaOperacion),fecha(i.fechaConfirmacion),i.codigoVisible??i.codigo??'',i.cliente??'',conceptos[i.concepto]??i.concepto,i.proyecto??'',i.lote??'',i.venta??i.reserva??'',i.metodoPago??'',i.cuentaReceptora??'',i.moneda,i.monto,estados[i.estadoPresentacion??i.estado]??i.estado,estados[i.situacionLiquidacion??'']??'',[(i.idSolicitud?'ANU-'+String(i.idSolicitud).padStart(6,'0'):''),...(i.liquidaciones??[]).map(l=>'ANU-'+String(l.idSolicitud).padStart(6,'0'))].filter(Boolean).join(', '),i.comprobanteVisible??i.comprobante??'',i.motivoRechazo??'',i.estadoPresentacion==='RECHAZADO'?fecha(i.fechaOrdenHora??i.fechaOperacion):''];
  const widths=[24,24,28,30,25,35,16,26,22,32,12,20,22,25,30,27,45,24];
  if(dir==='TODOS')hoja('Movimientos '+moneda,['Dirección',...headers],items.map(i=>[i.direccion??'',...fila(i)]),[16,...widths],[13]);
  if(dir!=='EGRESO'){const ingresos=items.filter(i=>i.direccion==='INGRESO');hoja('Ingresos '+moneda,headers,ingresos.map(fila),widths,[12]);for(const [nombre,cs] of [['Separaciones',['SEPARACION']],['Ventas',['INICIAL','CONTADO','VENTA']],['Cuotas',['CUOTA','FINANCIAMIENTO']]] as const)hoja(nombre+' '+moneda,headers,ingresos.filter(i=>(cs as readonly string[]).includes(i.concepto)).map(fila),widths,[12]);}
  if(dir!=='INGRESO')hoja('Egresos '+moneda,headers,items.filter(i=>i.direccion==='EGRESO').map(fila),widths,[12]);
 }
 indice.getCell('A1').value='MONOLITHE | '+titulo;indice.getCell('A1').font={size:18,bold:true};indice.getCell('A2').value=desde+' al '+hasta+' · hora Lima';indice.getCell('A3').value='Moneda operativa: PEN. El período global se aplica a todo el archivo, no a los filtros de la tabla.';indice.getCell('A4').value='Confirmados por fecha de confirmación; rechazados por fecha de rechazo; otros por fecha de operación.';
 indice.getColumn(1).width=80;wb.worksheets.filter(w=>w!==indice).forEach((w,i)=>{const c=indice.getCell(i+6,1);c.value={text:w.name,hyperlink:"#'"+w.name+"'!A1"};c.font={color:{argb:'FF2563EB'},underline:true};});
 const b=await wb.xlsx.writeBuffer();const url=URL.createObjectURL(new Blob([b],{type:'application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'}));const a=document.createElement('a');a.href=url;a.download='Monolithe-'+alcance+'-'+desde+'-'+hasta+'.xlsx';document.body.appendChild(a);a.click();a.remove();window.setTimeout(()=>URL.revokeObjectURL(url),1000);
}
