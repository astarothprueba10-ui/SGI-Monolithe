/** Acepta solo un token de asistencia o el enlace QR de este Backoffice; nunca navega al contenido escaneado. */
export function codigoQrAsistencia(texto:string,origen:string):string|null {
 const valor=texto.trim();
 if(/^[a-f0-9]{64}$/.test(valor))return valor;
 if(valor.length>2048)return null;
 try{
  const url=new URL(valor);
  if(url.origin!==origen||url.pathname!=='/mi-asistencia'||url.search||url.username||url.password)return null;
  const params=new URLSearchParams(url.hash.slice(1)),codigo=params.get('qr');
  return codigo&&params.getAll('qr').length===1&&Array.from(params.keys()).length===1&&/^[a-f0-9]{64}$/.test(codigo)?codigo:null;
 }catch{return null;}
}
