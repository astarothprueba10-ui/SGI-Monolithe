// Documento interno, nunca un recibo ni acreditación. PDF ASCII sin dependencias.
export function crearDeclaracionEfectivo(datos:{venta:string;concepto:string;monto:number;cuenta:string;fecha:string}):File{
 const limpio=(s:string)=>s.normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/[^\x20-\x7e]/g,' ').slice(0,115).replace(/[\\()]/g,'\\$&');
 const lineas=['MONOLITHE - DECLARACION DE EFECTIVO','PENDIENTE DE VERIFICACION POR FINANZAS','No acredita la recepcion del dinero ni es un recibo de caja.','Venta: '+datos.venta,'Concepto: '+datos.concepto,'Importe declarado: S/ '+datos.monto.toFixed(2),'Caja declarada: '+datos.cuenta,'Fecha declarada: '+datos.fecha,'Origen: declaracion del cliente en Portal Cliente.','Finanzas debe comprobar el ingreso real antes de aprobar.'];
 const stream='BT /F1 11 Tf 45 780 Td 19 TL '+lineas.map((l,i)=>(i?'T* ':'')+'('+limpio(l)+') Tj').join('\n')+' ET\n';
 const objetos=['<< /Type /Catalog /Pages 2 0 R >>','<< /Type /Pages /Kids [3 0 R] /Count 1 >>','<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R >> >> /Contents 5 0 R >>','<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>','<< /Length '+stream.length+' >>\nstream\n'+stream+'endstream'];
 let pdf='%PDF-1.4\n';const offsets=[0];objetos.forEach((o,i)=>{offsets.push(pdf.length);pdf+=(i+1)+' 0 obj\n'+o+'\nendobj\n';});const inicio=pdf.length;
 pdf+='xref\n0 '+offsets.length+'\n0000000000 65535 f \n'+offsets.slice(1).map(n=>String(n).padStart(10,'0')+' 00000 n \n').join('')+'trailer\n<< /Size '+offsets.length+' /Root 1 0 R >>\nstartxref\n'+inicio+'\n%%EOF\n';
 return new File([pdf],'DECLARACION-EFECTIVO-PENDIENTE-'+crypto.randomUUID()+'.pdf',{type:'application/pdf'});
}
