-- 193: búsquedas por lote, códigos visibles coherentes y datos de mora.
-- Mantiene IDs, códigos originales, permisos y datos históricos.
BEGIN;
CREATE OR REPLACE FUNCTION public.sp_fin_opciones_registro_cuota_v1(p_actor bigint, p_busqueda character varying DEFAULT NULL::character varying, p_limite integer DEFAULT 60)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_items jsonb;
 v_metodos jsonb;
 v_busqueda text:=coalesce(btrim(p_busqueda),'');
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
     p_actor,'finance.create'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.create.'; END IF;
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 100
    OR length(v_busqueda)>120
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Consulta de cuotas inválida.'; END IF;
 SELECT coalesce(jsonb_agg(to_jsonb(t) ORDER BY t.codigo_venta,t.numero_cuota),'[]'::jsonb)
 INTO v_items FROM (
   SELECT v.id_venta,v.codigo AS codigo_venta,
     pp.id_plan_pago,c.id_cuota,c.numero_cuota,c.fecha_vencimiento,
     l.codigo AS lote,ip.nombre AS proyecto,titular.comprador,mon.codigo AS moneda,
     c.monto_cuota,public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota) saldo_pendiente
   FROM public.pag_cuotas c
   JOIN public.pag_planes_pago pp ON pp.id_plan_pago=c.id_plan_pago
     AND pp.es_vigente=true
   JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
     AND ep.codigo='ACTIVO'
   JOIN public.ven_ventas v ON v.id_venta=pp.id_venta
   JOIN public.cfg_estados_cuota ec ON ec.id_estado_cuota=c.id_estado_cuota
   JOIN public.inm_lotes l ON l.id_lote=v.id_lote
   JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
   JOIN public.cfg_monedas mon ON mon.id_moneda=pp.id_moneda
   LEFT JOIN LATERAL (SELECT trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS comprador FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente JOIN public.core_personas per ON per.id_persona=cl.id_persona WHERE vc.id_venta=v.id_venta AND vc.titular=true ORDER BY vc.id_cliente LIMIT 1) titular ON true
   WHERE ec.codigo<>'ANULADA'
     AND EXISTS(SELECT 1 FROM public.ven_contratos ct
       JOIN public.cfg_estados_contrato ce ON ce.id_estado_contrato=ct.id_estado_contrato
       WHERE ct.id_venta=v.id_venta AND ce.codigo='VIGENTE'
         AND ct.fecha_firma IS NOT NULL)
     AND public.fn_fin_saldo_cuota_confirmado_v1(c.id_cuota)>0
     AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
       OR pp.codigo ILIKE '%'||v_busqueda||'%'
       OR l.codigo ILIKE '%'||v_busqueda||'%')
   ORDER BY v.codigo,c.numero_cuota LIMIT p_limite
 ) t;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'idMetodoPago',id_metodo_pago,'codigo',codigo,'nombre',nombre)
   ORDER BY id_metodo_pago),'[]'::jsonb)
 INTO v_metodos FROM public.cfg_metodos_pago WHERE activo=true;
 RETURN jsonb_build_object('items',v_items,'metodos',v_metodos);
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v1(p_actor bigint, p_estado character varying DEFAULT 'TODOS'::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_destino character varying DEFAULT 'TODOS'::character varying)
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
   SELECT v.id_voucher,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ELSE v.codigo END AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      p.id_pago,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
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
       OR (EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) AND (('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ILIKE '%'||v_busqueda||'%' OR ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ILIKE '%'||v_busqueda||'%'))
       OR ve.codigo ILIKE '%'||v_busqueda||'%'
       OR coalesce(titular.nombre_cliente,'') ILIKE '%'||v_busqueda||'%')
 )
 SELECT count(*)::integer INTO v_total FROM disponibles;

 WITH disponibles AS (
   SELECT v.id_voucher,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ELSE v.codigo END AS codigo_voucher,ev.codigo AS estado_voucher,
      ev.nombre AS nombre_estado_voucher,
      p.id_pago,CASE WHEN EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) THEN ('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ELSE p.codigo END AS codigo_pago,p.id_venta,p.id_plan_pago,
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
       OR (EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_voucher=v.id_voucher) AND (('PAG-CUO-'||to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(p.id_pago::text,greatest(6,length(p.id_pago::text)),'0')) ILIKE '%'||v_busqueda||'%' OR ('VOU-CUO-'||to_char(v.fecha_creacion AT TIME ZONE 'America/Lima','YYYY')||'-'||lpad(v.id_voucher::text,greatest(6,length(v.id_voucher::text)),'0')) ILIKE '%'||v_busqueda||'%'))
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

CREATE OR REPLACE FUNCTION public.sp_fin_alertas_cuotas_v1(p_actor bigint, p_tipo character varying DEFAULT 'TODAS'::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_corte date:=(now() AT TIME ZONE 'America/Lima')::date;
 v_total integer;
 v_proximas integer;
 v_vencidas integer;
 v_monto_proximo numeric;
 v_monto_vencido numeric;
 v_items jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0
    OR NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(
        p_actor,'sales.view'::varchar),false)
 THEN RAISE EXCEPTION 'ACCESO_DENEGADO|No tiene permisos para consultar alertas financieras.'; END IF;
 IF p_tipo IS NULL OR p_tipo NOT IN('TODAS','CUOTA_PROXIMA','CUOTA_VENCIDA')
    OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 10000
    OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
 THEN RAISE EXCEPTION 'FILTROS_INVALIDOS|Tipo o paginación incorrectos.'; END IF;
 SELECT
   COUNT(*) FILTER(WHERE p_tipo='TODAS' OR tipo_alerta=p_tipo)::integer,
   COUNT(*) FILTER(WHERE tipo_alerta='CUOTA_PROXIMA')::integer,
   COUNT(*) FILTER(WHERE tipo_alerta='CUOTA_VENCIDA')::integer,
   COALESCE(SUM(saldo_cuota) FILTER(WHERE tipo_alerta='CUOTA_PROXIMA'),0),
   COALESCE(SUM(saldo_cuota) FILTER(WHERE tipo_alerta='CUOTA_VENCIDA'),0)
 INTO v_total,v_proximas,v_vencidas,v_monto_proximo,v_monto_vencido
 FROM public.fn_fin_alertas_cuotas_base_v1(v_corte) a
 WHERE public.fn_crm_puede_consultar_venta_v1(p_actor,a.id_venta);
 SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'idCuota',a.id_cuota,'idPlanPago',a.id_plan_pago,
    'idVenta',a.id_venta,'codigoVenta',a.codigo_venta,
    'idCliente',a.id_cliente,'comprador',a.comprador,
    'lote',(SELECT l.codigo FROM public.ven_ventas v JOIN public.inm_lotes l ON l.id_lote=v.id_lote WHERE v.id_venta=a.id_venta),
    'proyecto',(SELECT ip.nombre FROM public.ven_ventas v JOIN public.inm_lotes l ON l.id_lote=v.id_lote JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto WHERE v.id_venta=a.id_venta),
    'numeroCuota',a.numero_cuota,'fechaVencimiento',
      to_char(a.fecha_vencimiento,'YYYY-MM-DD'),
    'montoCuota',a.monto_cuota,'abonadoConfirmado',a.abonado_confirmado,
    'saldoCuota',a.saldo_cuota,'estadoCuota',a.estado_cuota,
    'tipoAlerta',a.tipo_alerta,'diasMora',a.dias_mora,
    'diasParaVencer',a.dias_para_vencer
 ) ORDER BY CASE WHEN a.tipo_alerta='CUOTA_VENCIDA' THEN 0 ELSE 1 END,
 a.fecha_vencimiento,a.id_cuota),'[]'::jsonb)
 INTO v_items
 FROM (
   SELECT * FROM public.fn_fin_alertas_cuotas_base_v1(v_corte) r
   WHERE (p_tipo='TODAS' OR r.tipo_alerta=p_tipo)
     AND public.fn_crm_puede_consultar_venta_v1(p_actor,r.id_venta)
   ORDER BY CASE WHEN r.tipo_alerta='CUOTA_VENCIDA' THEN 0 ELSE 1 END,
            r.fecha_vencimiento,r.id_cuota
   LIMIT p_tamano OFFSET (p_pagina-1)*p_tamano
 ) a;
 RETURN jsonb_build_object(
   'fechaCorte',to_char(v_corte,'YYYY-MM-DD'),
   'tipo',p_tipo,'pagina',p_pagina,'tamano',p_tamano,
   'total',v_total,'paginas',CEIL(v_total::numeric/p_tamano)::integer,
   'proximas',v_proximas,'vencidas',v_vencidas,
   'montoProximo',v_monto_proximo,'montoVencido',v_monto_vencido,
   'items',v_items);
END;
$function$;

-- Consulta exclusiva de Finanzas (sin alterar el alcance comercial de alertas).
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_cuotas_vencidas_v1(p_actor bigint, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 p_tipo constant varchar:='CUOTA_VENCIDA';
 v_corte date:=(now() AT TIME ZONE 'America/Lima')::date;
 v_total integer;
 v_proximas integer;
 v_vencidas integer;
 v_monto_proximo numeric;
 v_monto_vencido numeric;
 v_items jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0
    OR NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(
        p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'ACCESO_DENEGADO|No tiene permisos para consultar alertas financieras.'; END IF;
 IF p_tipo IS NULL OR p_tipo NOT IN('TODAS','CUOTA_PROXIMA','CUOTA_VENCIDA')
    OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 10000
    OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
 THEN RAISE EXCEPTION 'FILTROS_INVALIDOS|Tipo o paginación incorrectos.'; END IF;
 SELECT
   COUNT(*) FILTER(WHERE p_tipo='TODAS' OR tipo_alerta=p_tipo)::integer,
   COUNT(*) FILTER(WHERE tipo_alerta='CUOTA_PROXIMA')::integer,
   COUNT(*) FILTER(WHERE tipo_alerta='CUOTA_VENCIDA')::integer,
   COALESCE(SUM(saldo_cuota) FILTER(WHERE tipo_alerta='CUOTA_PROXIMA'),0),
   COALESCE(SUM(saldo_cuota) FILTER(WHERE tipo_alerta='CUOTA_VENCIDA'),0)
 INTO v_total,v_proximas,v_vencidas,v_monto_proximo,v_monto_vencido
 FROM public.fn_fin_alertas_cuotas_base_v1(v_corte) a
 ;
 SELECT COALESCE(jsonb_agg(jsonb_build_object(
    'idCuota',a.id_cuota,'idPlanPago',a.id_plan_pago,
    'idVenta',a.id_venta,'codigoVenta',a.codigo_venta,
    'idCliente',a.id_cliente,'comprador',a.comprador,
    'lote',(SELECT l.codigo FROM public.ven_ventas v JOIN public.inm_lotes l ON l.id_lote=v.id_lote WHERE v.id_venta=a.id_venta),
    'proyecto',(SELECT ip.nombre FROM public.ven_ventas v JOIN public.inm_lotes l ON l.id_lote=v.id_lote JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto WHERE v.id_venta=a.id_venta),
    'numeroCuota',a.numero_cuota,'fechaVencimiento',
      to_char(a.fecha_vencimiento,'YYYY-MM-DD'),
    'montoCuota',a.monto_cuota,'abonadoConfirmado',a.abonado_confirmado,
    'saldoCuota',a.saldo_cuota,'estadoCuota',a.estado_cuota,
    'tipoAlerta',a.tipo_alerta,'diasMora',a.dias_mora,
    'diasParaVencer',a.dias_para_vencer
 ) ORDER BY CASE WHEN a.tipo_alerta='CUOTA_VENCIDA' THEN 0 ELSE 1 END,
 a.fecha_vencimiento,a.id_cuota),'[]'::jsonb)
 INTO v_items
 FROM (
   SELECT * FROM public.fn_fin_alertas_cuotas_base_v1(v_corte) r
   WHERE (p_tipo='TODAS' OR r.tipo_alerta=p_tipo)
   ORDER BY CASE WHEN r.tipo_alerta='CUOTA_VENCIDA' THEN 0 ELSE 1 END,
            r.fecha_vencimiento,r.id_cuota
   LIMIT p_tamano OFFSET (p_pagina-1)*p_tamano
 ) a;
 RETURN jsonb_build_object(
   'fechaCorte',to_char(v_corte,'YYYY-MM-DD'),
   'tipo',p_tipo,'pagina',p_pagina,'tamano',p_tamano,
   'total',v_total,'paginas',CEIL(v_total::numeric/p_tamano)::integer,
   'proximas',v_proximas,'vencidas',v_vencidas,
   'montoProximo',v_monto_proximo,'montoVencido',v_monto_vencido,
   'items',v_items);
END;
$function$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_cuotas_vencidas_v1(bigint,integer,integer) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_cuotas_vencidas_v1(bigint,integer,integer) TO sigi_app_user, sgi_backend_user;
COMMIT;
