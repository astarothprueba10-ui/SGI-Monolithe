-- 186: clientes y estados legibles en separaciones vencidas; filtros de cobros de ventas antes de paginar.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v3(p_actor bigint, p_estado character varying, p_busqueda character varying, p_pagina integer, p_tamano integer, p_metodo character varying, p_desde date, p_hasta date DEFAULT NULL::date, p_proyecto bigint DEFAULT NULL::bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_estado varchar:=coalesce(nullif(btrim(p_estado),''),'TODOS');v_busqueda text:=coalesce(btrim(p_busqueda),'');v_pagina int:=coalesce(p_pagina,1);v_tamano int:=coalesce(p_tamano,15);v_total bigint;v_items jsonb;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view.'; END IF;
 IF v_estado NOT IN('TODOS','PENDIENTE','VIGENTE','VENCIDA') OR v_pagina NOT BETWEEN 1 AND 100000 OR v_tamano NOT BETWEEN 1 AND 100 OR length(v_busqueda)>120 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros inválidos.'; END IF;
 IF (p_proyecto IS NOT NULL AND p_proyecto<=0) OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de método o fechas inválidos.'; END IF;
 WITH base AS (
       SELECT r.id_reserva AS "idReserva",r.codigo::text AS "codigo",
        r.fecha_vencimiento AS "fechaVencimiento",
        e.codigo::text AS "estadoReserva",el.codigo::text AS "estadoLote",el.nombre::text AS "estadoLoteNombre",
 nullif(btrim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),'') AS cliente,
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
 LEFT JOIN public.core_personas per ON per.id_persona=r.id_persona
      WHERE e.codigo IN('PENDIENTE','VIGENTE','VENCIDA') AND r.fecha_vencimiento <= now()
 AND (v_estado='TODOS' OR e.codigo=v_estado)
 AND (p_proyecto IS NULL OR pr.id_proyecto=p_proyecto)
 AND (p_metodo='TODOS' OR EXISTS(SELECT 1 FROM (SELECT DISTINCT mp.codigo,mp.nombre FROM public.pag_pagos p JOIN public.cfg_metodos_pago mp USING(id_metodo_pago) JOIN public.cfg_estados_pago ep USING(id_estado_pago) WHERE ((p.id_reserva=r.id_reserva AND NOT EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_abonos_v1 a WHERE a.id_pago=p.id_pago)) OR EXISTS(SELECT 1 FROM public.pag_separaciones_grupo_distribucion_v1 d WHERE d.id_pago=p.id_pago AND d.id_reserva=r.id_reserva)) AND ep.codigo<>'ANULADO') m WHERE m.codigo=p_metodo))
 AND (p_desde IS NULL OR (r.fecha_vencimiento AT TIME ZONE 'America/Lima')::date>=p_desde)
 AND (p_hasta IS NULL OR (r.fecha_vencimiento AT TIME ZONE 'America/Lima')::date<=p_hasta)
 AND (v_busqueda='' OR r.codigo ILIKE '%'||v_busqueda||'%' OR l.codigo ILIKE '%'||v_busqueda||'%' OR pr.nombre ILIKE '%'||v_busqueda||'%' OR concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno) ILIKE '%'||v_busqueda||'%')

 ), pagina AS (SELECT * FROM base ORDER BY "fechaVencimiento","idReserva" LIMIT v_tamano OFFSET (v_pagina-1)*v_tamano)
 SELECT (SELECT count(*) FROM base),coalesce((SELECT jsonb_agg(to_jsonb(x) ORDER BY x."fechaVencimiento",x."idReserva") FROM pagina x),'[]'::jsonb) INTO v_total,v_items;
 RETURN jsonb_build_object('proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),'items',v_items,'total',v_total,'pagina',v_pagina,'tamano',v_tamano,'paginas',greatest(1,ceil(v_total::numeric/v_tamano)::integer),'soloConsulta',true);
END $function$;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v1(p_actor bigint, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20,p_proyecto bigint DEFAULT NULL,p_tipo varchar DEFAULT 'TODOS',p_metodo varchar DEFAULT 'TODOS',p_desde date DEFAULT NULL,p_hasta date DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_busqueda text:=lower(btrim(coalesce(p_busqueda,'')));
 v_resultado jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR NOT coalesce(
   public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false
 ) THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view para consultar cobros pendientes.'; END IF;
 IF length(v_busqueda)>120 OR p_pagina IS NULL OR p_pagina<1 OR p_pagina>10000
   OR p_tamano IS NULL OR p_tamano<1 OR p_tamano>100
 OR (p_proyecto IS NOT NULL AND p_proyecto<=0) OR p_tipo IS NULL OR p_tipo NOT IN('TODOS','INICIAL','CONTADO')
 OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros de cobros pendientes inválidos.'; END IF;

 WITH base AS (
  SELECT
    v.id_venta AS "idVenta",
    v.codigo::text AS "codigoVenta",
    v.fecha_venta AS "fechaVenta",
    l.codigo::text AS "codigoLote",
    ip.nombre::text AS "proyecto",
    nullif(btrim(concat_ws(' ',cp.nombres,cp.apellido_paterno,cp.apellido_materno)),'')::text AS "comprador",
    m.tipo_abono::text AS "tipoAbono",
    mp.nombre::text AS "metodoPago",
    m.numero_operacion::text AS "numeroOperacion",
    m.monto_pendiente_revision AS "montoOriginal",
    greatest(0,m.monto_pendiente_revision-COALESCE((
      SELECT sum(d.monto) FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='CONCILIADO'
    ),0)) AS "montoPendiente",
    COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'idDesglose',d.id_desglose,'idComprobante',d.id_comprobante,
        'monto',d.monto,'numeroOperacion',d.numero_operacion,
        'estado',d.estado,'motivo',d.motivo,
        'idPago',d.id_pago,'idMovimiento',d.id_movimiento,
        'fechaRevision',d.fecha_revision
      ) ORDER BY d.id_desglose)
      FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v.id_venta
    ),'[]'::jsonb) AS "desgloses",
    (SELECT COUNT(*)::int FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='CONCILIADO') AS "comprobantesConciliados",
    (SELECT COUNT(*)::int FROM public.fin_ventas_desglose_comprobantes_v1 d
      WHERE d.id_venta=v.id_venta AND d.estado='APROBADO') AS "comprobantesAprobados",
    m.estado_revision::text AS "estadoRevision",
    (SELECT MIN(co.id_comprobante) FROM public.ven_ventas_comprobantes co
      WHERE co.id_venta=v.id_venta) AS "idComprobante",
    CASE WHEN ob.motivo IS NOT NULL THEN 'OBSERVADO' ELSE (SELECT rev.decision FROM public.fin_revisiones_comprobantes_venta_v1 rev WHERE rev.id_venta=v.id_venta ORDER BY rev.id_revision DESC LIMIT 1)::text END AS "ultimaDecision",
    coalesce(ob.motivo,(SELECT LEFT(rev.motivo,250) FROM public.fin_revisiones_comprobantes_venta_v1 rev WHERE rev.id_venta=v.id_venta ORDER BY rev.id_revision DESC LIMIT 1)::text) AS "observacion",
    ev.codigo::text AS "estadoVenta",
    con.codigo::text AS "codigoContrato",
    con.estado::text AS "estadoContrato",
    COALESCE((SELECT count(*) FROM public.ven_ventas_comprobantes co
      WHERE co.id_venta=v.id_venta),0)::integer AS "comprobantes",
    COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
        'idComprobante',c.id_comprobante,'nombreArchivo',c.nombre_archivo,
        'estadoRevision',c.estado_revision,'tipoMime',c.tipo_mime,
        'tamanioBytes',c.tamanio_bytes) ORDER BY c.id_comprobante)
      FROM public.ven_ventas_comprobantes c WHERE c.id_venta=v.id_venta
    ),'[]'::jsonb) AS "archivos"
  FROM public.ven_ventas_medios_pago m
  JOIN public.ven_ventas v ON v.id_venta=m.id_venta
  JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
  JOIN public.inm_lotes l ON l.id_lote=v.id_lote
  JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
  JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=m.id_metodo_pago
  LEFT JOIN LATERAL (
    SELECT ct.codigo, ec.codigo AS estado
    FROM public.ven_contratos ct
    JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
    WHERE ct.id_venta=v.id_venta
    ORDER BY ct.id_contrato DESC LIMIT 1
  ) con ON true
  LEFT JOIN public.ven_ventas_clientes vc ON vc.id_venta=v.id_venta AND vc.titular
  LEFT JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
  LEFT JOIN public.core_personas cp ON cp.id_persona=cl.id_persona
  LEFT JOIN LATERAL (SELECT o.motivo FROM sgi_finanzas_privado.venta_observaciones_v1 o WHERE o.id_venta=v.id_venta AND o.observado_en IS NOT NULL AND o.id_comprobante IS NULL AND o.id_desglose IS NULL ORDER BY o.observado_en DESC,o.id_observacion LIMIT 1) ob ON NOT EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes cc WHERE cc.id_venta=v.id_venta)
  WHERE m.estado_revision IN ('PENDIENTE','APROBADO')
    AND (p_proyecto IS NULL OR ip.id_proyecto=p_proyecto)
    AND (p_tipo='TODOS' OR m.tipo_abono=p_tipo)
    AND (p_metodo='TODOS' OR mp.codigo=p_metodo)
    AND (p_desde IS NULL OR (v.fecha_venta AT TIME ZONE 'America/Lima')::date>=p_desde)
    AND (p_hasta IS NULL OR (v.fecha_venta AT TIME ZONE 'America/Lima')::date<=p_hasta)
    AND NOT EXISTS (SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rev
      WHERE rev.id_venta=v.id_venta AND rev.id_pago IS NOT NULL)
    AND (NOT EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=v.id_venta)
      OR EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
        WHERE d.id_venta=v.id_venta AND d.estado<>'CONCILIADO'))
    AND (v_busqueda='' OR lower(v.codigo) LIKE '%'||v_busqueda||'%'
      OR lower(coalesce(con.codigo,'')) LIKE '%'||v_busqueda||'%'
      OR lower(l.codigo) LIKE '%'||v_busqueda||'%'
      OR lower(ip.nombre) LIKE '%'||v_busqueda||'%'
      OR lower(concat_ws(' ',cp.nombres,cp.apellido_paterno,cp.apellido_materno))
         LIKE '%'||v_busqueda||'%')
 ),
 pagina AS (
   SELECT * FROM base ORDER BY "idVenta" DESC
   LIMIT p_tamano OFFSET ((p_pagina-1)*p_tamano)
 )
 SELECT jsonb_build_object(
   'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),
   'total',(SELECT count(*) FROM base),
   'montoPendiente',(SELECT coalesce(sum("montoPendiente"),0) FROM base),
   'porVerificar',(SELECT count(*) FROM base WHERE "estadoRevision"='PENDIENTE'),
   'porConciliar',(SELECT count(*) FROM base WHERE "estadoRevision"='APROBADO'
      OR "comprobantesAprobados">0),
   'pagina',p_pagina,
   'tamano',p_tamano,
   'paginas',greatest(1,ceil((SELECT count(*) FROM base)::numeric/p_tamano)::int),
   'items',(SELECT coalesce(jsonb_agg(to_jsonb(pg) ORDER BY pg."idVenta" DESC),'[]'::jsonb) FROM pagina pg),
   'requiereAprobacionYConciliacion',true
 ) INTO v_resultado;
 RETURN v_resultado;
END $function$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v3(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_vencidas_separacion_filtros_v3(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v1(bigint,varchar,integer,integer,bigint,varchar,varchar,date,date) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v1(bigint,varchar,integer,integer,bigint,varchar,varchar,date,date) TO sigi_app_user,sgi_backend_user;
COMMIT;
