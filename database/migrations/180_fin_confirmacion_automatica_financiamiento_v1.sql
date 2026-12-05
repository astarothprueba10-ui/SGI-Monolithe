-- 180: operaciones financieras atómicas y bandejas por destino.
BEGIN;
INSERT INTO public.fin_categorias(id_tipo_movimiento_financiero,codigo,nombre,descripcion,activo)
SELECT t.id_tipo_movimiento_financiero,'INGRESO_CUOTA_VENTA','Cobro de cuota de venta financiada','Ingreso por cuotas de financiamiento',true
FROM public.cfg_tipos_movimiento_financiero t WHERE t.codigo='INGRESO'
AND NOT EXISTS(SELECT 1 FROM public.fin_categorias c WHERE c.codigo='INGRESO_CUOTA_VENTA');

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v1(p_actor bigint, p_estado character varying DEFAULT 'TODOS'::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_destino varchar DEFAULT 'TODOS')
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_estado varchar:=coalesce(nullif(btrim(p_estado),''),'TODOS');
 v_busqueda text:=coalesce(nullif(btrim(p_busqueda),''),'');
 v_total integer;
 v_items jsonb;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
     p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|No tiene acceso a comprobantes financieros.'; END IF;
 IF p_destino IS NULL OR p_destino NOT IN('TODOS','CUOTA','INICIAL','HISTORICO') OR v_estado NOT IN('TODOS','PENDIENTE','APROBADO','RECHAZADO')
    OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 10000
    OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
    OR length(v_busqueda)>120
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de comprobantes incorrectos.'; END IF;

 WITH disponibles AS (
   SELECT v.id_voucher,v.codigo AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      p.id_pago,p.codigo AS codigo_pago,p.id_venta,p.id_plan_pago,
      ve.codigo AS codigo_venta,p.monto AS monto_pago,
      pe.codigo AS estado_pago,
      mp.nombre AS metodo_pago,mp.codigo AS codigo_metodo,p.numero_operacion,mon.codigo AS moneda,
      l.codigo AS lote,ip.nombre AS proyecto,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END AS tipo_destino,
      (SELECT cc.id_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS id_cuota,
      (SELECT cu.numero_cuota FROM public.pag_cargas_voucher_cuota cc JOIN public.pag_cuotas cu USING(id_cuota) WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS numero_cuota,
      coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0) AS monto_aplicado,
      EXISTS(SELECT 1 FROM public.fin_movimientos fm JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero) WHERE fm.id_pago=p.id_pago AND em.codigo='CONFIRMADO') AS conciliado,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      COALESCE(titular.nombre_cliente,'') AS nombre_cliente,
      COALESCE(obj.archivo_presente,false) AS archivo_disponible
   FROM public.pag_vouchers v
   JOIN public.pag_pagos p ON p.id_pago=v.id_pago
     AND p.id_reserva IS NULL AND p.id_venta IS NOT NULL
     AND p.id_plan_pago IS NOT NULL
   JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
   JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
   LEFT JOIN public.inm_lotes l ON l.id_lote=ve.id_lote
   LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
   JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
   JOIN public.cfg_estados_pago pe ON pe.id_estado_pago=p.id_estado_pago
   JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
   LEFT JOIN LATERAL (
     SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS nombre_cliente
     FROM public.ven_ventas_clientes vc
     JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
     JOIN public.core_personas per ON per.id_persona=cl.id_persona
     WHERE vc.id_venta=p.id_venta AND vc.titular=true
     ORDER BY vc.id_cliente DESC LIMIT 1
   ) titular ON true
   LEFT JOIN LATERAL (
     SELECT true AS archivo_presente
     FROM storage.objects o
     WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v.clave_archivo
       AND o.archived_at IS NULL AND o.is_delete_marker=false
       AND v.clave_archivo ~
         '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
       AND lower(coalesce(o.metadata->>'mimetype',''))=v.tipo_mime
       AND coalesce((o.metadata->>'size')::bigint,0)=v.tamanio_bytes
       AND coalesce(v.tamanio_bytes,0) BETWEEN 1 AND 5242880
     LIMIT 1
   ) obj ON true
   WHERE v.activo=true
     AND (p_destino='TODOS' OR p_destino=(CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END))
     AND (v_estado='TODOS' OR ev.codigo=v_estado)
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR p.codigo ILIKE '%'||v_busqueda||'%'
       OR ve.codigo ILIKE '%'||v_busqueda||'%'
       OR coalesce(titular.nombre_cliente,'') ILIKE '%'||v_busqueda||'%')
 )
 SELECT count(*)::integer INTO v_total FROM disponibles;

 WITH disponibles AS (
   SELECT v.id_voucher,v.codigo AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      p.id_pago,p.codigo AS codigo_pago,p.id_venta,p.id_plan_pago,
      ve.codigo AS codigo_venta,p.monto AS monto_pago,
      pe.codigo AS estado_pago,mp.nombre AS metodo_pago,mp.codigo AS codigo_metodo,p.numero_operacion,mon.codigo AS moneda,
      l.codigo AS lote,ip.nombre AS proyecto,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END AS tipo_destino,
      (SELECT cc.id_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS id_cuota,
      (SELECT cu.numero_cuota FROM public.pag_cargas_voucher_cuota cc JOIN public.pag_cuotas cu USING(id_cuota) WHERE cc.id_voucher=v.id_voucher LIMIT 1) AS numero_cuota,
      coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0) AS monto_aplicado,
      EXISTS(SELECT 1 FROM public.fin_movimientos fm JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero) WHERE fm.id_pago=p.id_pago AND em.codigo='CONFIRMADO') AS conciliado,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      coalesce(titular.nombre_cliente,'') AS nombre_cliente,
      coalesce(obj.archivo_presente,false) AS archivo_disponible
   FROM public.pag_vouchers v
   JOIN public.pag_pagos p ON p.id_pago=v.id_pago
     AND p.id_reserva IS NULL AND p.id_venta IS NOT NULL
     AND p.id_plan_pago IS NOT NULL
   JOIN public.ven_ventas ve ON ve.id_venta=p.id_venta
   JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
   LEFT JOIN public.inm_lotes l ON l.id_lote=ve.id_lote
   LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
   JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
   JOIN public.cfg_estados_pago pe ON pe.id_estado_pago=p.id_estado_pago
   JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
   LEFT JOIN LATERAL (
     SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS nombre_cliente
     FROM public.ven_ventas_clientes vc
     JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
     JOIN public.core_personas per ON per.id_persona=cl.id_persona
     WHERE vc.id_venta=p.id_venta AND vc.titular=true
     ORDER BY vc.id_cliente DESC LIMIT 1
   ) titular ON true
   LEFT JOIN LATERAL (
     SELECT true AS archivo_presente
     FROM storage.objects o
     WHERE o.bucket_id='vouchers-ventas-private' AND o.name=v.clave_archivo
       AND o.archived_at IS NULL AND o.is_delete_marker=false
       AND v.clave_archivo ~
         '^ventas/p-[0-9]+/l-[0-9]+/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}\.(pdf|jpg|png|webp)$'
       AND lower(coalesce(o.metadata->>'mimetype',''))=v.tipo_mime
       AND coalesce((o.metadata->>'size')::bigint,0)=v.tamanio_bytes
       AND coalesce(v.tamanio_bytes,0) BETWEEN 1 AND 5242880
     LIMIT 1
   ) obj ON true
   WHERE v.activo=true
     AND (p_destino='TODOS' OR p_destino=(CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=v.id_voucher) THEN 'INICIAL'
        WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN 'CUOTA'
        ELSE 'HISTORICO' END))
     AND (v_estado='TODOS' OR ev.codigo=v_estado)
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR p.codigo ILIKE '%'||v_busqueda||'%'
       OR ve.codigo ILIKE '%'||v_busqueda||'%'
       OR coalesce(titular.nombre_cliente,'') ILIKE '%'||v_busqueda||'%')
 )
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.id_voucher DESC),'[]'::jsonb)
 INTO v_items
 FROM (
   SELECT * FROM disponibles ORDER BY id_voucher DESC
   LIMIT p_tamano OFFSET (p_pagina-1)*p_tamano
 ) t;

 RETURN jsonb_build_object(
   'items',v_items,'total',v_total,'pagina',p_pagina,'tamano',p_tamano,
   'paginas',greatest(1,ceil(v_total::numeric/p_tamano)::integer));
END;
$function$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v1(bigint,varchar,varchar,integer,integer,varchar) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v1(bigint,varchar,varchar,integer,integer,varchar) TO sigi_app_user,sgi_backend_user;

-- Se conserva la revisión original para clientes antiguos y operaciones de rechazo.
-- Nueva acción: revisión + aplicación al destino original + movimiento en una sola transacción.
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_confirmar_financiamiento_v1(
 p_actor bigint,p_voucher bigint,p_cuenta bigint,p_observaciones varchar
) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER
SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE r record; c record; a jsonb; decision jsonb; v_categoria bigint; v_estado int;
 v_mov bigint; v_monto_aplicado numeric; v_tipo varchar; v_cuota bigint; v_plan bigint;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.edit'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view y finance.edit.'; END IF;
 IF p_voucher IS NULL OR p_voucher<=0 OR p_cuenta IS NULL OR p_cuenta<=0
 OR length(coalesce(p_observaciones,''))>500 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Cuenta y comprobante obligatorios.'; END IF;
 SELECT p.id_plan_pago INTO v_plan FROM public.pag_vouchers v JOIN public.pag_pagos p USING(id_pago)
 WHERE v.id_voucher=p_voucher AND v.activo AND p.id_reserva IS NULL;
 IF v_plan IS NULL THEN RAISE EXCEPTION 'PAGO_NO_DISPONIBLE|Pago sin plan.'; END IF;
 -- Mismo orden de bloqueos que los procedimientos de revisión e imputación.
 PERFORM 1 FROM public.pag_planes_pago WHERE id_plan_pago=v_plan FOR UPDATE;
 SELECT cc.id_cuota INTO v_cuota FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=p_voucher;
 IF v_cuota IS NOT NULL THEN v_tipo:='CUOTA';
 ELSIF EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_voucher=p_voucher)
 THEN v_tipo:='INICIAL';
 ELSE RAISE EXCEPTION 'DESTINO_INVALIDO|Comprobante sin destino autorizado.'; END IF;
 IF v_cuota IS NOT NULL THEN PERFORM 1 FROM public.pag_cuotas WHERE id_cuota=v_cuota AND id_plan_pago=v_plan FOR UPDATE; END IF;
 -- Los procedimientos existentes verifican archivo, segregación, saldo, contrato y auditoría.
 decision:=public.sp_finanzas_revisar_voucher_financiamiento_v2(p_actor,p_voucher,true,NULL::varchar,p_observaciones);
 SELECT p.*,mp.codigo metodo INTO STRICT r FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago)
 WHERE p.id_pago=(decision->>'idPago')::bigint AND p.id_plan_pago=v_plan FOR UPDATE OF p;
 SELECT cf.id_moneda,cf.activo,cf.permite_ingresos,cf.fecha_cierre,cf.codigo,t.codigo tipo INTO c
 FROM public.fin_cuentas_financieras cf JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
 WHERE cf.id_cuenta_financiera=p_cuenta FOR UPDATE OF cf;
 IF NOT FOUND OR c.activo IS DISTINCT FROM true OR c.permite_ingresos IS DISTINCT FROM true
 OR c.fecha_cierre IS NOT NULL OR c.codigo ILIKE 'DEMO-%' OR c.id_moneda IS DISTINCT FROM r.id_moneda
 OR NOT ((r.metodo IN ('TRANSFERENCIA','DEPOSITO') AND c.tipo='BANCO')
 OR (r.metodo='EFECTIVO' AND c.tipo='CAJA') OR (r.metodo='YAPE_PLIN' AND c.tipo='BILLETERA_DIGITAL'))
 THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta real, activa, moneda y medio compatibles obligatorios.'; END IF;
 SELECT cat.id_categoria INTO STRICT v_categoria FROM public.fin_categorias cat
 JOIN public.cfg_tipos_movimiento_financiero t USING(id_tipo_movimiento_financiero)
 WHERE cat.activo AND t.codigo='INGRESO' AND cat.codigo=CASE WHEN v_tipo='CUOTA' THEN 'INGRESO_CUOTA_VENTA' ELSE 'INGRESO_INICIAL_VENTA' END;
 SELECT id_estado_movimiento_financiero INTO STRICT v_estado FROM public.cfg_estados_movimiento_financiero WHERE codigo='CONFIRMADO' AND activo;
 SELECT coalesce(sum(monto_aplicado),0) INTO v_monto_aplicado FROM public.pag_aplicaciones_pago WHERE id_pago=r.id_pago AND activo;
 SELECT id_movimiento INTO v_mov FROM public.fin_movimientos WHERE id_pago=r.id_pago;
 IF v_mov IS NOT NULL OR v_monto_aplicado<>0 OR (decision->>'reutilizado')::boolean THEN
   IF v_monto_aplicado=r.monto AND v_mov IS NOT NULL AND EXISTS(
     SELECT 1 FROM public.fin_movimientos fm WHERE fm.id_movimiento=v_mov AND fm.id_cuenta_financiera=p_cuenta
     AND fm.id_categoria=v_categoria AND fm.id_estado_movimiento_financiero=v_estado AND fm.monto=r.monto)
     AND EXISTS(SELECT 1 FROM public.pag_imputaciones_operaciones_v1 op JOIN public.pag_aplicaciones_pago ap USING(id_aplicacion_pago)
       WHERE op.id_pago=r.id_pago AND op.id_solicitud=md5('fin-auto-v1:'||r.id_pago::text)::uuid AND ap.activo)
   THEN RETURN decision||jsonb_build_object('saldoAplicado',r.monto,'resolucionAutomatica',true,'idMovimiento',v_mov,'reutilizado',true); END IF;
   RAISE EXCEPTION 'CONCILIACION_CONFLICTO|Pago previamente procesado o revertido. Revisar incidencia.';
 END IF;
 a:=public.sp_fin_aplicar_pago_confirmado_v1(p_actor,md5('fin-auto-v1:'||r.id_pago::text)::uuid,r.id_pago,v_tipo,v_cuota,r.monto,'Aplicación automática al confirmar ingreso');
 IF (a->>'activo')::boolean IS DISTINCT FROM true OR (a->>'montoAplicado')::numeric IS DISTINCT FROM r.monto
 THEN RAISE EXCEPTION 'APLICACION_INCOMPLETA|No se pudo aplicar el importe completo.'; END IF;
 INSERT INTO public.fin_movimientos(id_categoria,id_cuenta_financiera,id_estado_movimiento_financiero,id_pago,codigo,monto,fecha_movimiento,numero_operacion,concepto,descripcion,id_usuario_registro,id_usuario_confirmacion,fecha_confirmacion)
 VALUES(v_categoria,p_cuenta,v_estado,r.id_pago,'FIN-PAG-'||r.id_pago::text,r.monto,r.fecha_operacion,r.numero_operacion,
 left('Ingreso por '||lower(v_tipo)||' - '||r.codigo,180),'Confirmación financiera y aplicación automática',p_actor,p_actor,now())
 RETURNING id_movimiento INTO v_mov;
 RETURN decision||jsonb_build_object('saldoAplicado',r.monto,'resolucionAutomatica',true,'idMovimiento',v_mov,'idAplicacion',a->'idAplicacion');
END $$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_confirmar_financiamiento_v1(bigint,bigint,bigint,varchar) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_confirmar_financiamiento_v1(bigint,bigint,bigint,varchar) TO sigi_app_user,sgi_backend_user;
COMMIT;
