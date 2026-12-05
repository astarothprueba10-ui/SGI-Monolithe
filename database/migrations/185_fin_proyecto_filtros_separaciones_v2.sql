-- 185: filtro exacto por proyecto y catálogo independiente de la paginación. Solo consultas; conserva las funciones v1.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_vouchers_separacion_filtros_v2(p_actor bigint, p_estado character varying, p_busqueda character varying, p_pagina integer, p_tamano integer,p_metodo varchar,p_desde date,p_hasta date DEFAULT NULL,p_proyecto bigint DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
    v_total bigint;
    v_items jsonb;
    v_pagina integer := coalesce(p_pagina,1);
    v_tamano integer := coalesce(p_tamano,20);
    v_estado varchar := coalesce(nullif(btrim(p_estado),''),'TODOS');
    v_busqueda text := coalesce(nullif(btrim(p_busqueda),''),'');
BEGIN
    IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor, 'finance.view'::varchar),false) THEN
        RAISE EXCEPTION 'DENEGADO|No tiene autorizacion para consultar Finanzas.';
    END IF;
    IF v_pagina<1 OR v_pagina>100000 OR v_tamano<1 OR v_tamano>100 OR length(v_busqueda)>120
       OR v_estado NOT IN ('TODOS','PENDIENTE','APROBADO','RECHAZADO') THEN
        RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de comprobantes invalidos.';
    END IF;

IF (p_proyecto IS NOT NULL AND p_proyecto<=0) OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de método o fechas inválidos.'; END IF;
    SELECT count(*) INTO v_total
      FROM public.pag_vouchers v
      JOIN public.pag_pagos p ON p.id_pago=v.id_pago AND p.id_reserva IS NOT NULL
      JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
      JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
      JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
      JOIN public.core_personas per ON per.id_persona=r.id_persona
      JOIN public.inm_lotes l ON l.id_lote=r.id_lote
      JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
     WHERE (v_estado='TODOS' OR ev.codigo=v_estado)
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto)
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo)
 AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde)
 AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta)

       AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
            OR p.codigo ILIKE '%'||v_busqueda||'%'
            OR r.codigo ILIKE '%'||v_busqueda||'%'
            OR l.codigo ILIKE '%'||v_busqueda||'%'
 OR pr.nombre ILIKE '%'||v_busqueda||'%'
            OR concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno) ILIKE '%'||v_busqueda||'%');

    SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id_voucher DESC),'[]'::jsonb)
      INTO v_items
    FROM (
        SELECT (SELECT a.id_grupo::text FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AS id_grupo,
    (SELECT string_agg(l2.codigo, ', ' ORDER BY l2.codigo) FROM public.pag_separaciones_grupo_abonos_v1 a JOIN public.ven_separaciones_grupo_lotes_v1 g USING(id_grupo) JOIN public.ven_reservas r2 USING(id_reserva) JOIN public.inm_lotes l2 ON l2.id_lote=r2.id_lote WHERE a.id_pago=p.id_pago) AS lotes_grupo, v.id_voucher,v.codigo codigo_voucher,ev.codigo estado_voucher,
               ev.nombre nombre_estado_voucher,v.nombre_archivo_original nombre_archivo,
               v.clave_archivo,v.tipo_mime,v.tamanio_bytes,v.fecha_carga,
               p.id_pago,p.codigo codigo_pago,ep.codigo estado_pago,p.monto,
               mp.codigo metodo_pago,mp.nombre nombre_metodo_pago,p.numero_operacion,
               r.id_reserva,r.codigo codigo_reserva,r.fecha_reserva,r.fecha_vencimiento,
               r.id_lote,l.codigo codigo_lote,pr.nombre AS proyecto,r.id_persona,
               btrim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) nombre_cliente,
               (SELECT d.numero_documento FROM public.core_personas_documentos d
                WHERE d.id_persona=r.id_persona AND d.activo=true
                ORDER BY d.principal DESC,d.id_persona_documento DESC LIMIT 1) documento_cliente,
               v.fecha_validacion,v.motivo_rechazo,v.observaciones_validacion
          FROM public.pag_vouchers v
          JOIN public.pag_pagos p ON p.id_pago=v.id_pago AND p.id_reserva IS NOT NULL
          JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
          JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=v.id_estado_voucher
          JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
          JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
          JOIN public.core_personas per ON per.id_persona=r.id_persona
          JOIN public.inm_lotes l ON l.id_lote=r.id_lote
      JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
         WHERE (v_estado='TODOS' OR ev.codigo=v_estado)
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto)
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo)
 AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde)
 AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta)

           AND (v_busqueda='' OR v.codigo ILIKE '%'||v_busqueda||'%'
                OR p.codigo ILIKE '%'||v_busqueda||'%'
                OR r.codigo ILIKE '%'||v_busqueda||'%'
                OR l.codigo ILIKE '%'||v_busqueda||'%'
 OR pr.nombre ILIKE '%'||v_busqueda||'%'
                OR concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno) ILIKE '%'||v_busqueda||'%')
         ORDER BY v.id_voucher DESC
         LIMIT v_tamano OFFSET (v_pagina-1)*v_tamano
    ) x;

    RETURN jsonb_build_object('proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),'items',v_items,'total',v_total,'pagina',v_pagina,
                               'tamano',v_tamano,'paginas',greatest(1,ceil(v_total::numeric/v_tamano)::integer));
END;
$function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_conciliaciones_separacion_filtros_v2(p_actor bigint, p_estado character varying DEFAULT 'TODOS'::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20,p_metodo varchar DEFAULT 'TODOS',p_desde date DEFAULT NULL,p_hasta date DEFAULT NULL,p_proyecto bigint DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_estado varchar:=upper(coalesce(nullif(btrim(p_estado),''),'TODOS'));
 v_busqueda text:=coalesce(nullif(btrim(p_busqueda),''),'');
 v_pagina integer:=coalesce(p_pagina,1);
 v_tamano integer:=coalesce(p_tamano,20);
 v_total bigint;v_items jsonb;v_cuentas jsonb;v_categorias jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR NOT coalesce(
  public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false
 ) THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view.'; END IF;
 IF v_estado NOT IN ('TODOS','PENDIENTE','CONCILIADO','REQUIERE_REVISION')
 OR v_pagina<1 OR v_pagina>100000 OR v_tamano<1 OR v_tamano>100 OR length(v_busqueda)>120 THEN
   RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de conciliacion invalidos.';
 END IF;

IF (p_proyecto IS NOT NULL AND p_proyecto<=0) OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de método o fechas inválidos.'; END IF;
 SELECT COUNT(*) INTO v_total
 FROM public.pag_pagos p
 JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
 JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
 JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
 JOIN public.core_personas per ON per.id_persona=r.id_persona
 JOIN public.inm_lotes l ON l.id_lote=r.id_lote
 JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
 LEFT JOIN public.ven_ventas venta ON venta.id_venta=p.id_venta
 LEFT JOIN public.fin_movimientos fm ON fm.id_pago=p.id_pago
 LEFT JOIN public.cfg_estados_movimiento_financiero em
  ON em.id_estado_movimiento_financiero=fm.id_estado_movimiento_financiero
 WHERE ep.codigo='CONFIRMADO'
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto)
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo)
 AND (p_desde IS NULL OR (p.fecha_operacion AT TIME ZONE 'America/Lima')::date>=p_desde)
 AND (p_hasta IS NULL OR (p.fecha_operacion AT TIME ZONE 'America/Lima')::date<=p_hasta)

 AND EXISTS (
    SELECT 1 FROM public.pag_vouchers vou
    JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vou.id_estado_voucher
    WHERE vou.id_pago=p.id_pago AND vou.activo AND ev.codigo='APROBADO'
 )
 AND (v_estado='TODOS'
  OR (v_estado='PENDIENTE' AND fm.id_movimiento IS NULL)
  OR (v_estado='CONCILIADO' AND em.codigo='CONFIRMADO')
  OR (v_estado='REQUIERE_REVISION' AND fm.id_movimiento IS NOT NULL AND em.codigo<>'CONFIRMADO'))
 AND (v_busqueda='' OR p.codigo ILIKE '%'||v_busqueda||'%'
  OR r.codigo ILIKE '%'||v_busqueda||'%'
  OR l.codigo ILIKE '%'||v_busqueda||'%'
 OR pr.nombre ILIKE '%'||v_busqueda||'%'
  OR coalesce(venta.codigo,'') ILIKE '%'||v_busqueda||'%'
  OR btrim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) ILIKE '%'||v_busqueda||'%');

 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id_pago DESC),'[]'::jsonb) INTO v_items
 FROM (
  SELECT (SELECT a.id_grupo::text FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago) AS id_grupo,
    (SELECT string_agg(l2.codigo, ', ' ORDER BY l2.codigo) FROM public.pag_separaciones_grupo_abonos_v1 a JOIN public.ven_separaciones_grupo_lotes_v1 g USING(id_grupo) JOIN public.ven_reservas r2 USING(id_reserva) JOIN public.inm_lotes l2 ON l2.id_lote=r2.id_lote WHERE a.id_pago=p.id_pago) AS lotes_grupo, p.id_pago,p.codigo AS codigo_pago,p.monto,mo.codigo AS moneda,
    mp.codigo AS metodo_pago,mp.nombre AS nombre_metodo_pago,p.numero_operacion,p.fecha_operacion,p.fecha_confirmacion,
    r.id_reserva,r.codigo AS codigo_reserva,l.codigo AS codigo_lote,pr.nombre AS proyecto,
    btrim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) AS comprador,
    p.id_venta,venta.codigo AS codigo_venta,
    fm.id_movimiento,fm.codigo AS codigo_movimiento,fm.id_cuenta_financiera,fm.id_categoria,
    CASE WHEN fm.id_movimiento IS NULL THEN 'PENDIENTE'
         WHEN em.codigo='CONFIRMADO' THEN 'CONCILIADO'
         ELSE 'REQUIERE_REVISION' END AS estado_conciliacion,
    coalesce(cu.codigo,'') AS codigo_cuenta,
    (cu.codigo LIKE 'DEMO-%') AS cuenta_demo
  FROM public.pag_pagos p
  JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
  JOIN public.cfg_monedas mo ON mo.id_moneda=p.id_moneda
  JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
  JOIN public.core_personas per ON per.id_persona=r.id_persona
  JOIN public.inm_lotes l ON l.id_lote=r.id_lote
 JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
  LEFT JOIN public.ven_ventas venta ON venta.id_venta=p.id_venta
  LEFT JOIN public.fin_movimientos fm ON fm.id_pago=p.id_pago
  LEFT JOIN public.cfg_estados_movimiento_financiero em
    ON em.id_estado_movimiento_financiero=fm.id_estado_movimiento_financiero
  LEFT JOIN public.fin_cuentas_financieras cu ON cu.id_cuenta_financiera=fm.id_cuenta_financiera
  WHERE ep.codigo='CONFIRMADO'
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto)
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo)
 AND (p_desde IS NULL OR (p.fecha_operacion AT TIME ZONE 'America/Lima')::date>=p_desde)
 AND (p_hasta IS NULL OR (p.fecha_operacion AT TIME ZONE 'America/Lima')::date<=p_hasta)

  AND EXISTS (SELECT 1 FROM public.pag_vouchers vou
    JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vou.id_estado_voucher
    WHERE vou.id_pago=p.id_pago AND vou.activo AND ev.codigo='APROBADO')
  AND (v_estado='TODOS'
   OR (v_estado='PENDIENTE' AND fm.id_movimiento IS NULL)
   OR (v_estado='CONCILIADO' AND em.codigo='CONFIRMADO')
   OR (v_estado='REQUIERE_REVISION' AND fm.id_movimiento IS NOT NULL AND em.codigo<>'CONFIRMADO'))
  AND (v_busqueda='' OR p.codigo ILIKE '%'||v_busqueda||'%'
   OR r.codigo ILIKE '%'||v_busqueda||'%'
   OR l.codigo ILIKE '%'||v_busqueda||'%'
 OR pr.nombre ILIKE '%'||v_busqueda||'%'
   OR coalesce(venta.codigo,'') ILIKE '%'||v_busqueda||'%'
   OR btrim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)) ILIKE '%'||v_busqueda||'%')
  ORDER BY p.id_pago DESC LIMIT v_tamano OFFSET (v_pagina-1)*v_tamano
 ) x;

 SELECT coalesce(jsonb_agg(jsonb_build_object(
  'id_cuenta_financiera',cu.id_cuenta_financiera,'codigo',cu.codigo,
  'nombre',cu.nombre,'moneda',mo.codigo,'tipo',tc.codigo,
  'es_demo',cu.codigo LIKE 'DEMO-%'
 ) ORDER BY cu.codigo),'[]'::jsonb)
 INTO v_cuentas
 FROM public.fin_cuentas_financieras cu
 JOIN public.cfg_monedas mo ON mo.id_moneda=cu.id_moneda
 JOIN public.cfg_tipos_cuenta_financiera tc ON tc.id_tipo_cuenta_financiera=cu.id_tipo_cuenta_financiera
 WHERE cu.activo AND cu.permite_ingresos AND tc.activo;

 SELECT coalesce(jsonb_agg(jsonb_build_object(
   'id_categoria',cat.id_categoria,'codigo',cat.codigo,'nombre',cat.nombre
 ) ORDER BY cat.codigo),'[]'::jsonb)
 INTO v_categorias
 FROM public.fin_categorias cat
 JOIN public.cfg_tipos_movimiento_financiero tipo
   ON tipo.id_tipo_movimiento_financiero=cat.id_tipo_movimiento_financiero
 WHERE cat.activo AND tipo.activo AND tipo.codigo='INGRESO';

 RETURN jsonb_build_object('proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),
  'items',v_items,'total',v_total,'pagina',v_pagina,'tamano',v_tamano,
  'paginas',greatest(1,ceil(v_total::numeric/v_tamano)::integer),
  'cuentas',v_cuentas,'categorias',v_categorias
 );
END;
$function$;
CREATE FUNCTION sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v2(p_actor bigint,p_estado varchar,p_busqueda varchar,p_pagina integer,p_tamano integer,p_metodo varchar,p_desde date,p_hasta date DEFAULT NULL,p_proyecto bigint DEFAULT NULL)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
DECLARE v_estado varchar:=coalesce(nullif(btrim(p_estado),''),'TODOS');v_busqueda text:=coalesce(btrim(p_busqueda),'');v_pagina int:=coalesce(p_pagina,1);v_tamano int:=coalesce(p_tamano,15);v_total bigint;v_items jsonb;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view.'; END IF;
 IF v_estado NOT IN('TODOS','PENDIENTE','VIGENTE','VENCIDA') OR v_pagina NOT BETWEEN 1 AND 100000 OR v_tamano NOT BETWEEN 1 AND 100 OR length(v_busqueda)>120 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros inválidos.'; END IF;
 IF (p_proyecto IS NOT NULL AND p_proyecto<=0) OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de método o fechas inválidos.'; END IF;
 WITH base AS (
       SELECT r.id_reserva AS "idReserva",r.codigo::text AS "codigo",
        r.fecha_vencimiento AS "fechaVencimiento",
        e.codigo::text AS "estadoReserva",el.codigo::text AS "estadoLote",
        l.codigo::text AS "codigoLote",pr.nombre::text AS "proyecto",
        r.monto_reserva AS "montoReserva",
        CASE WHEN EXISTS(SELECT 1 FROM public.ven_separaciones_grupo_lotes_v1 g WHERE g.id_reserva=r.id_reserva) THEN
          coalesce((SELECT sum(d.monto) FROM public.pag_separaciones_grupo_distribucion_v1 d JOIN public.pag_pagos p USING(id_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE d.id_reserva=r.id_reserva AND ep.codigo='CONFIRMADO'),0)
          ELSE coalesce((SELECT SUM(p.monto) FROM public.pag_pagos p JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE p.id_reserva=r.id_reserva AND ep.codigo='CONFIRMADO'),0) END::numeric AS "montoConfirmado",
        COALESCE((
          SELECT COUNT(*) FROM public.pag_pagos p
          JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
          WHERE ep.codigo='REGISTRADO' AND ((p.id_reserva=r.id_reserva AND NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago)) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=r.id_reserva))
        ),0)::int AS "pagosEnRevision",
        (EXISTS(SELECT 1 FROM public.ven_separaciones_grupo_lotes_v1 g WHERE g.id_reserva=r.id_reserva) OR EXISTS (
          SELECT 1 FROM public.pag_pagos p
          JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
          WHERE p.id_reserva=r.id_reserva AND ep.codigo<>'ANULADO'
        ) OR EXISTS (
          SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta ev
            ON ev.id_estado_venta=v.id_estado_venta
          WHERE v.id_lote=r.id_lote AND ev.codigo<>'ANULADA'
        )) AS "requiereRevision",
        r.fecha_reserva AS "fechaReserva",
 coalesce((SELECT string_agg(m.nombre,', ' ORDER BY m.nombre) FROM (SELECT DISTINCT mp.codigo,mp.nombre FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE ((p.id_reserva=r.id_reserva AND NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago)) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=r.id_reserva)) AND ep.codigo<>'ANULADO') m),'—') AS "metodosPago"
      FROM public.ven_reservas r
      JOIN public.cfg_estados_reserva e ON e.id_estado_reserva=r.id_estado_reserva
      JOIN public.inm_lotes l ON l.id_lote=r.id_lote
      JOIN public.cfg_estados_lote el ON el.id_estado_lote=l.id_estado_lote
      JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
      WHERE e.codigo IN('PENDIENTE','VIGENTE','VENCIDA') AND r.fecha_vencimiento <= now()
 AND (v_estado='TODOS' OR e.codigo=v_estado)
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto)
 AND (p_metodo='TODOS' OR EXISTS(SELECT 1 FROM (SELECT DISTINCT mp.codigo,mp.nombre FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE ((p.id_reserva=r.id_reserva AND NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago)) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=r.id_reserva)) AND ep.codigo<>'ANULADO') m WHERE m.codigo=p_metodo))
 AND (p_desde IS NULL OR (r.fecha_vencimiento AT TIME ZONE 'America/Lima')::date>=p_desde)
 AND (p_hasta IS NULL OR (r.fecha_vencimiento AT TIME ZONE 'America/Lima')::date<=p_hasta)
 AND (v_busqueda='' OR r.codigo ILIKE '%'||v_busqueda||'%' OR l.codigo ILIKE '%'||v_busqueda||'%' OR pr.nombre ILIKE '%'||v_busqueda||'%')

 ), pagina AS (SELECT * FROM base ORDER BY "fechaVencimiento","idReserva" LIMIT v_tamano OFFSET (v_pagina-1)*v_tamano)
 SELECT (SELECT count(*) FROM base),coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."fechaVencimiento",x."idReserva") FROM pagina x),'[]'::jsonb) INTO v_total,v_items;
 RETURN jsonb_build_object('proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),'items',v_items,'total',v_total,'pagina',v_pagina,'tamano',v_tamano,'paginas',greatest(1,ceil(v_total::numeric/v_tamano)::integer),'soloConsulta',true);
END $fn$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_vouchers_separacion_filtros_v2(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_vouchers_separacion_filtros_v2(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_conciliaciones_separacion_filtros_v2(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_conciliaciones_separacion_filtros_v2(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v2(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v2(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint) TO sigi_app_user,sgi_backend_user;
COMMIT;
