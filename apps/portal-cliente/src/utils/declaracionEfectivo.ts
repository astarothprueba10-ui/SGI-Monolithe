// Declaración interna, nunca recibo de caja. PDF vectorial sin dependencias.
type DatosEfectivo={venta:string;concepto:string;monto:number;cuenta:string;fecha:string;cliente?:string;proyectoLote?:string};
export function crearDeclaracionEfectivo(datos:DatosEfectivo):File {
 const ascii=(s:string)=>s.normalize('NFD').replace(/[\u0300-\u036f]/g,'').replace(/[^\x20-\x7e]/g,' ');
 const escape=(s:string)=>ascii(s).replace(/[\\()]/g,'\\$&');
 const cmd:string[]=[];
 const navy='0.063 0.129 0.204',ink='0.10 0.17 0.24',muted='0.34 0.41 0.48',line='0.85 0.88 0.90',pale='0.95 0.97 0.98',gold='0.83 0.68 0.32';
 const rect=(x:number,y:number,w:number,h:number,color:string)=>cmd.push(color+' rg '+x+' '+y+' '+w+' '+h+' re f');
 const text=(x:number,y:number,s:string,size=11,bold=false,color=ink)=>cmd.push('BT /'+(bold?'F2':'F1')+' '+size+' Tf '+color+' rg 1 0 0 1 '+x+' '+y+' Tm ('+escape(s)+') Tj ET');
 const wrap=(s:string,max:number)=>{const out:string[]=[];let row='';for(const word of ascii(s).split(/\s+/)){if(row.length+word.length+1>max&&row){out.push(row);row='';}while(word.length>max){if(row){out.push(row);row='';}out.push(word.slice(0,max));break;}row+=(row?' ':'')+word.slice(0,max);}if(row)out.push(row);return out.slice(0,3);};
 const field=(label:string,value:string,y:number)=>{text(58,y,label.toUpperCase(),9,true,muted);wrap(value||'-',68).forEach((l,i)=>text(58,y-19-i*14,l,12,true));};
 rect(0,692,595,150,navy);rect(44,808,38,3,gold);
 text(44,780,'MONOLITHE',17,true,'1 1 1');text(44,740,'Declaracion de pago en efectivo',23,true,'1 1 1');text(44,715,'Registro del cliente | Pendiente de verificacion por Finanzas',11,false,'0.83 0.88 0.94');
 rect(44,606,507,67,pale);text(58,653,'IMPORTE DECLARADO',10,true,muted);text(58,622,'S/ '+datos.monto.toLocaleString('en-US',{minimumFractionDigits:2,maximumFractionDigits:2}),26,true);
 rect(44,590,507,1,line);text(44,568,'DATOS DE LA OPERACION',10,true,muted);
 field('Venta',datos.venta,541);field('Concepto',datos.concepto,480);field('Caja declarada',datos.cuenta,419);
 field('Fecha declarada',/^\d{4}-\d{2}-\d{2}$/.test(datos.fecha)?datos.fecha.split('-').reverse().join('/'):datos.fecha,358);
 field('Origen','Portal Cliente',297);
 rect(44,150,507,89,'0.99 0.97 0.91');rect(44,150,4,89,gold);
 text(58,216,'IMPORTANTE | DECLARACION, NO RECIBO',11,true);
 text(58,196,'Este documento no acredita la recepcion definitiva del dinero.',11);
 text(58,179,'Finanzas debe cotejar el ingreso real antes de aprobar el pago.',11);
 text(58,163,'No constituye un recibo de caja ni una confirmacion de abono.',10,false,muted);
 rect(44,107,507,1,line);text(44,86,'MONOLITHE | Gestion de pagos y comprobantes',9,true,muted);text(44,68,'Documento generado por el sistema a partir de los datos declarados.',9,false,muted);
 const stream=cmd.join('\n')+'\n';
 const objetos=['<< /Type /Catalog /Pages 2 0 R >>','<< /Type /Pages /Kids [3 0 R] /Count 1 >>','<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595 842] /Resources << /Font << /F1 4 0 R /F2 5 0 R >> >> /Contents 6 0 R >>','<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica >>','<< /Type /Font /Subtype /Type1 /BaseFont /Helvetica-Bold >>','<< /Length '+stream.length+' >>\nstream\n'+stream+'endstream'];
 let pdf='%PDF-1.4\n';const offsets=[0];objetos.forEach((o,i)=>{offsets.push(pdf.length);pdf+=(i+1)+' 0 obj\n'+o+'\nendobj\n';});const inicio=pdf.length;
 pdf+='xref\n0 '+offsets.length+'\n0000000000 65535 f \n'+offsets.slice(1).map(n=>String(n).padStart(10,'0')+' 00000 n \n').join('')+'trailer\n<< /Size '+offsets.length+' /Root 1 0 R >>\nstartxref\n'+inicio+'\n%%EOF\n';
 return new File([pdf],'DECLARACION-EFECTIVO-PENDIENTE-'+crypto.randomUUID()+'.pdf',{type:'application/pdf'});
}
