const {test}=require('node:test');
const assert=require('node:assert/strict');
const fs=require('node:fs');const path=require('node:path');
const read=p=>fs.readFileSync(path.resolve(__dirname,'../../..',p),'utf8');
test('rechazo de venta declarado sin pago conserva historia sin crear movimiento',()=>{
 const s=read('database/migrations/219_finanzas_ventas_rechazadas_v1.sql');
 assert.match(s,/ventas_rechazos_definitivos_v1/);assert.match(s,/b.origen='RECHAZO_VENTA' THEN 'RECHAZADO'/);
 assert.match(s,/NOT EXISTS\(SELECT 1 FROM public.pag_pagos pp/);assert.doesNotMatch(s,/INSERT INTO public\.(pag_pagos|fin_movimientos)/i);
});
test('correo nuevo, privado y con reintentos',()=>{
 const s=read('database/migrations/220_portal_correo_rechazo_v1.sql');
 assert.match(s,/AFTER UPDATE OF id_estado_voucher/);assert.match(s,/ON CONFLICT\(id_voucher\) DO NOTHING/);assert.match(s,/FOR UPDATE SKIP LOCKED/);assert.match(s,/c.verificado AND c.activo AND c.permite_notificaciones/);
 assert.match(s,/ENABLE ROW LEVEL SECURITY/);assert.match(s,/FROM PUBLIC,anon,authenticated/);
});
test('campana distingue cambios de estado y filtra rutas',()=>{
 const s=read('apps/portal-cliente/src/components/portal/PortalNotificationsBell.tsx');
 assert.match(s,/a.id\+': '\+a.tipo|a.id\+':'\+a.tipo/);assert.match(s,/portal-cliente\/alertas/);assert.match(s,/permitida\(a.ruta\)/);
 const a=read('apps/portal-cliente/src/App.tsx');assert.match(a,/rutaConRetorno\('\/login',retorno\)/);
});
