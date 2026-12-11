/** Solo enlaces directos de WhatsApp; no navegar a Contacto ni a dominios arbitrarios. */
export function resolverWhatsApp(enlace:string|undefined,telefono:string,respaldo:string):string{
 try{
  const u=new URL(enlace??'');
  if(u.protocol==='https:'&&!u.username&&!u.password&&!u.port){
   const n=u.hostname==='wa.me'?u.pathname.slice(1):u.hostname==='api.whatsapp.com'&&u.pathname==='/send'?u.searchParams.get('phone'):null;
   if(n&&/^[1-9]\d{7,14}$/.test(n))return 'https://wa.me/'+n+(u.searchParams.has('text')?'?text='+encodeURIComponent(u.searchParams.get('text')??''):'');
  }
 }catch{}
 const numero=(v:string)=>{const n=v.replace(/[^\d]/g,'');return /^9\d{8}$/.test(n)?'51'+n:/^[1-9]\d{7,14}$/.test(n)&&v.trim().startsWith('+')?n:'';};
 return 'https://wa.me/'+(numero(telefono)||numero(respaldo));
}
