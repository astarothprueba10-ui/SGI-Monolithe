/** Solo rutas internas expresamente autorizadas. No acepta URLs externas ni destinos arbitrarios. */
export function destinoPortalPermitido(path:string|null):string {
 if(path==='/portal/pagos'||/^\/portal\/pagos\?reintento=[0-9]{1,18}$/.test(path??''))return path!;
 if(path==='/portal/lote'||/^\/portal\/lote\?venta=[1-9][0-9]{0,17}$/.test(path??''))return path!;
 if(path==='/portal/cronograma'||/^\/portal\/cronograma\?venta=[1-9][0-9]{0,17}$/.test(path??''))return path!;
 return '/portal';
}
export function rutaConRetorno(ruta:string,destino:string|null):string {
 const seguro=destinoPortalPermitido(destino);
 return seguro==='/portal'?ruta:ruta+'?retorno='+encodeURIComponent(seguro);
}
