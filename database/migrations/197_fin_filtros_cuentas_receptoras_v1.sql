-- 197: filtros financieros antes de paginar, cuenta declarada o conciliada.
BEGIN;
CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v2(p_actor bigint, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_proyecto bigint DEFAULT NULL::bigint, p_tipo character varying DEFAULT 'TODOS'::character varying, p_metodo character varying DEFAULT 'TODOS'::character varying, p_desde date DEFAULT NULL::date, p_hasta date DEFAULT NULL::date,p_cuenta bigint DEFAULT NULL)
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
    mp.nombre::text AS "metodoPago", m.id_cuenta_declarada AS "idCuentaDeclarada",sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(m.id_cuenta_declarada) AS "cuentaReceptora",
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
    EXISTS(SELECT 1 FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(v.id_venta)) AS "subsanacionPendiente",
    COALESCE((SELECT jsonb_agg(o.id_comprobante) FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(v.id_venta) o WHERE o.id_comprobante IS NOT NULL),'[]'::jsonb) AS "comprobantesObservados",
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
    AND sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(v.id_venta)
    AND m.monto_pendiente_revision>0
    AND (p_proyecto IS NULL OR ip.id_proyecto=p_proyecto)
    AND (p_tipo='TODOS' OR m.tipo_abono=p_tipo)
    AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_cuenta IS NULL OR m.id_cuenta_declarada=p_cuenta)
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
   'cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),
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

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_vouchers_separacion_filtros_v3(p_actor bigint, p_estado character varying, p_busqueda character varying, p_pagina integer, p_tamano integer, p_metodo character varying, p_desde date, p_hasta date DEFAULT NULL::date, p_proyecto bigint DEFAULT NULL::bigint,p_cuenta bigint DEFAULT NULL)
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
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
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
               mp.codigo metodo_pago,mp.nombre nombre_metodo_pago,p.numero_operacion,p.id_cuenta_declarada,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)) AS cuenta_receptora,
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
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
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

    RETURN jsonb_build_object('cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),'items',v_items,'total',v_total,'pagina',v_pagina,
                               'tamano',v_tamano,'paginas',greatest(1,ceil(v_total::numeric/v_tamano)::integer));
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_conciliaciones_separacion_filtros_v3(p_actor bigint, p_estado character varying DEFAULT 'TODOS'::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_metodo character varying DEFAULT 'TODOS'::character varying, p_desde date DEFAULT NULL::date, p_hasta date DEFAULT NULL::date, p_proyecto bigint DEFAULT NULL::bigint,p_cuenta bigint DEFAULT NULL)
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
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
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
    coalesce(cu.codigo,'') AS codigo_cuenta,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)) AS cuenta_receptora,p.id_cuenta_declarada,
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
 AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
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

 RETURN jsonb_build_object('cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre,pr.id_proyecto),'[]'::jsonb) FROM public.inm_proyectos pr),
  'items',v_items,'total',v_total,'pagina',v_pagina,'tamano',v_tamano,
  'paginas',greatest(1,ceil(v_total::numeric/v_tamano)::integer),
  'cuentas',v_cuentas,'categorias',v_categorias
 );
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_historial_cobros_v2(p_actor bigint, p_busqueda text, p_concepto text, p_estado text, p_desde date, p_hasta date, p_proyecto text, p_moneda text, p_pagina integer, p_tamano integer,p_metodo text DEFAULT 'TODOS',p_cuenta bigint DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_resultado jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),false)
 THEN RAISE EXCEPTION 'ACCESO_DENEGADO|Requiere finance.view.'; END IF;
 IF p_busqueda IS NULL OR length(p_busqueda)>120 OR p_proyecto IS NULL OR length(p_proyecto)>200
 OR p_concepto IS NULL OR p_concepto NOT IN ('TODOS','SEPARACION','INICIAL','CUOTA','CONTADO','FINANCIAMIENTO','VENTA','OTRO')
 OR p_estado IS NULL OR p_estado NOT IN ('TODOS','CONFIRMADO','REGISTRADO','ANULADO')
 OR p_moneda IS NULL OR p_moneda !~ '^[A-Z]{3}$'
 OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 100000
 OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100
 OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta)
 THEN RAISE EXCEPTION 'FILTROS_INVALIDOS|Filtros del historial inválidos.'; END IF;

WITH f AS (
 SELECT CAST(p_busqueda AS text) texto,CAST(p_concepto AS text) concepto,CAST(p_estado AS text) estado,
 CAST(p_desde AS date) desde,CAST(p_hasta AS date) hasta,CAST(p_proyecto AS text) proyecto,
 CAST(p_moneda AS text) moneda,CAST(p_pagina AS integer) pagina,CAST(p_tamano AS integer) tamano
), pagos AS (
 SELECT p.id_pago AS "idPago",p.codigo,p.fecha_operacion AS "fechaOperacion",
 p.fecha_confirmacion AS "fechaConfirmacion",p.monto,ep.codigo AS estado,
 CASE WHEN p.id_reserva IS NOT NULL THEN 'SEPARACION' WHEN p.id_plan_pago IS NOT NULL THEN 'FINANCIAMIENTO'
 WHEN p.id_venta IS NOT NULL THEN 'VENTA' ELSE 'OTRO' END AS tipo,
 CASE WHEN p.id_reserva IS NOT NULL THEN 'SEPARACION'
 WHEN p.id_plan_pago IS NOT NULL AND EXISTS(SELECT 1 FROM public.pag_cargas_voucher_inicial_v1 ci WHERE ci.id_pago=p.id_pago) THEN 'INICIAL'
 WHEN p.id_plan_pago IS NOT NULL AND EXISTS(SELECT 1 FROM public.pag_cargas_voucher_cuota cc WHERE cc.id_pago=p.id_pago) THEN 'CUOTA'
 WHEN m.tipo_abono IN ('INICIAL','CONTADO') AND (
   EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rv WHERE rv.id_pago=p.id_pago AND rv.id_venta=v.id_venta)
   OR EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_pago=p.id_pago AND d.id_venta=v.id_venta)
 ) THEN m.tipo_abono
 WHEN p.id_plan_pago IS NOT NULL AND EXISTS(SELECT 1 FROM public.pag_aplicaciones_pago a JOIN public.cfg_tipos_aplicacion_pago ta USING(id_tipo_aplicacion_pago)
   WHERE a.id_pago=p.id_pago AND a.activo AND ta.codigo='INICIAL') THEN 'INICIAL'
 WHEN p.id_plan_pago IS NOT NULL THEN 'FINANCIAMIENTO'
 WHEN p.id_venta IS NOT NULL AND mv.codigo='CONTADO' THEN 'CONTADO'
 WHEN p.id_venta IS NOT NULL THEN 'VENTA' ELSE 'OTRO' END AS concepto,
 v.codigo AS venta,r.codigo AS reserva,p.numero_operacion AS referencia,
 vo.codigo AS comprobante,vo.id_voucher AS "idVoucher",ev.codigo AS "estadoVoucher",
 coalesce(ap.aplicado,0)+coalesce(public.fn_sep_grupo_pago_aplicado_v1(p.id_pago),0) AS "montoAplicado",
 nullif(trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),'') AS cliente,
 ip.nombre AS proyecto,l.codigo AS lote,mp.nombre AS "metodoPago",
 coalesce(cf.cuentas,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago))) AS "cuentaReceptora",mp.codigo::text AS "codigoMetodo",sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago) AS "idCuentaReceptora",mon.codigo AS moneda,p.id_plan_pago AS "idPlanPago",
 'PAGO'::text AS origen,v.id_venta AS "idVenta",
 to_char(p.fecha_creacion AT TIME ZONE 'America/Lima','YYYY') AS "anioPago",
 to_char(vo.fecha_creacion AT TIME ZONE 'America/Lima','YYYY') AS "anioVoucher"
 FROM public.pag_pagos p JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
 LEFT JOIN public.pag_planes_pago pp ON pp.id_plan_pago=p.id_plan_pago
 LEFT JOIN public.ven_ventas v ON v.id_venta=coalesce(p.id_venta,pp.id_venta)
 LEFT JOIN public.ven_ventas_medios_pago m ON m.id_venta=v.id_venta
 LEFT JOIN public.ven_reservas r ON r.id_reserva=p.id_reserva
 LEFT JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
 LEFT JOIN public.inm_lotes l ON l.id_lote=coalesce(r.id_lote,v.id_lote)
 LEFT JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
 LEFT JOIN LATERAL (SELECT cl.id_persona FROM public.ven_ventas_clientes vc
 JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
 WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) titular ON true
 LEFT JOIN public.core_personas per ON per.id_persona=coalesce(r.id_persona,titular.id_persona)
 LEFT JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=p.id_metodo_pago
 LEFT JOIN public.cfg_monedas mon ON mon.id_moneda=p.id_moneda
 LEFT JOIN LATERAL (SELECT z.codigo,z.id_voucher,z.id_estado_voucher,z.fecha_creacion FROM public.pag_vouchers z
 WHERE z.id_pago=p.id_pago AND z.activo ORDER BY z.numero_version DESC,z.id_voucher DESC LIMIT 1) vo ON true
 LEFT JOIN public.cfg_estados_voucher ev ON ev.id_estado_voucher=vo.id_estado_voucher
 LEFT JOIN LATERAL (SELECT sum(a.monto_aplicado) aplicado FROM public.pag_aplicaciones_pago a
 WHERE a.id_pago=p.id_pago AND a.activo) ap ON true
 LEFT JOIN LATERAL (SELECT string_agg(DISTINCT c.nombre,', ' ORDER BY c.nombre) cuentas
 FROM public.fin_movimientos fm JOIN public.fin_cuentas_financieras c ON c.id_cuenta_financiera=fm.id_cuenta_financiera
 JOIN public.cfg_estados_movimiento_financiero em ON em.id_estado_movimiento_financiero=fm.id_estado_movimiento_financiero
 WHERE fm.id_pago=p.id_pago AND em.codigo<>'ANULADO') cf ON true
), declarados AS (
 SELECT NULL::bigint AS "idPago", v.codigo, m.fecha_registro AS "fechaOperacion",
 NULL::timestamptz AS "fechaConfirmacion", saldo.monto, 'REGISTRADO' AS estado,
 'VENTA' AS tipo,m.tipo_abono AS concepto,v.codigo AS venta,NULL::varchar AS reserva,
 m.numero_operacion AS referencia,NULL::varchar AS comprobante,NULL::bigint AS "idVoucher",
 NULL::varchar AS "estadoVoucher",0::numeric AS "montoAplicado",
 nullif(trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno)),'') AS cliente,
 ip.nombre AS proyecto,l.codigo AS lote,mp.nombre AS "metodoPago",sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(m.id_cuenta_declarada) AS "cuentaReceptora",mp.codigo::text AS "codigoMetodo",m.id_cuenta_declarada AS "idCuentaReceptora",
 mon.codigo AS moneda,NULL::bigint AS "idPlanPago",'DECLARADO_VENTA'::text AS origen,v.id_venta AS "idVenta",NULL::text AS "anioPago",NULL::text AS "anioVoucher"
 FROM public.ven_ventas_medios_pago m
 JOIN public.ven_ventas v ON v.id_venta=m.id_venta
 JOIN public.cfg_estados_venta ev ON ev.id_estado_venta=v.id_estado_venta
 JOIN public.cfg_modalidades_venta mv ON mv.id_modalidad_venta=v.id_modalidad_venta
 JOIN public.inm_lotes l ON l.id_lote=v.id_lote
 JOIN public.inm_proyectos ip ON ip.id_proyecto=l.id_proyecto
 JOIN public.cfg_metodos_pago mp ON mp.id_metodo_pago=m.id_metodo_pago
 JOIN public.cfg_monedas mon ON mon.id_moneda=v.id_moneda
 LEFT JOIN LATERAL (SELECT cl.id_persona FROM public.ven_ventas_clientes vc
 JOIN public.crm_clientes cl ON cl.id_cliente=vc.id_cliente
 WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_venta_cliente LIMIT 1) titular ON true
 LEFT JOIN public.core_personas per ON per.id_persona=titular.id_persona
 CROSS JOIN LATERAL (
   SELECT greatest(m.monto_pendiente_revision-coalesce(sum(pg.monto),0),0) AS monto
   FROM pagos pg WHERE pg."idVenta"=v.id_venta AND pg.concepto=m.tipo_abono AND pg.estado<>'ANULADO'
 ) saldo
 WHERE m.estado_revision IN ('PENDIENTE','APROBADO') AND ev.codigo<>'ANULADA'
 AND ((m.tipo_abono='INICIAL' AND mv.codigo='FINANCIADA') OR (m.tipo_abono='CONTADO' AND mv.codigo='CONTADO'))
 AND saldo.monto>0
 AND NOT EXISTS(SELECT 1 FROM public.fin_revisiones_comprobantes_venta_v1 rv WHERE rv.id_venta=v.id_venta AND rv.id_pago IS NOT NULL)

), origenes AS (
 SELECT pg.*, 'PAGO:'||pg."idPago" AS "claveFila" FROM pagos pg
 UNION ALL
 SELECT d.*, 'DECLARADO:'||d."idVenta" AS "claveFila" FROM declarados d
), codificados AS (
 SELECT o.*,CASE o.concepto WHEN 'SEPARACION' THEN 'SEP' WHEN 'INICIAL' THEN 'INI'
 WHEN 'CUOTA' THEN 'CUO' WHEN 'CONTADO' THEN 'CON' ELSE 'OTR' END AS prefijo
 FROM origenes o
), base AS (
 SELECT c.*,
 CASE WHEN c."idPago" IS NOT NULL THEN 'PAG-'||c.prefijo||'-'||c."anioPago"||'-'||
 lpad(c."idPago"::text,greatest(6,length(c."idPago"::text)),'0') END AS "codigoVisible",
 CASE WHEN c."idVoucher" IS NOT NULL THEN 'VOU-'||c.prefijo||'-'||c."anioVoucher"||'-'||
 lpad(c."idVoucher"::text,greatest(6,length(c."idVoucher"::text)),'0') END AS "comprobanteVisible"
 FROM codificados c
), filtrado AS (
 SELECT b.* FROM base b CROSS JOIN f WHERE b.moneda=f.moneda AND (p_metodo='TODOS' OR b."codigoMetodo"=p_metodo) AND (p_cuenta IS NULL OR b."idCuentaReceptora"=p_cuenta)
 AND (f.concepto='TODOS' OR b.concepto=f.concepto)
 AND (f.estado='TODOS' OR b.estado=f.estado)
 AND (f.desde IS NULL OR (b."fechaOperacion" AT TIME ZONE 'America/Lima')::date>=f.desde)
 AND (f.hasta IS NULL OR (b."fechaOperacion" AT TIME ZONE 'America/Lima')::date<=f.hasta)
 AND (f.proyecto='' OR b.proyecto=f.proyecto)
 AND (f.texto='' OR strpos(lower(concat_ws(' ',b.codigo,b.referencia,b.venta,b.reserva,b.comprobante,b.cliente,b.lote,b.proyecto,b."codigoVisible",b."comprobanteVisible")),lower(f.texto))>0)
), resumen AS (
 SELECT count(*) total,coalesce(sum(monto) FILTER(WHERE estado='CONFIRMADO'),0) confirmado,
 coalesce(sum(monto) FILTER(WHERE estado='REGISTRADO'),0) registrado,
 coalesce(sum(monto) FILTER(WHERE estado='ANULADO'),0) anulado,
 coalesce(sum("montoAplicado") FILTER(WHERE estado='CONFIRMADO'),0) aplicado,
 coalesce(sum(greatest(monto-"montoAplicado",0)) FILTER(WHERE estado='CONFIRMADO' AND "idPlanPago" IS NOT NULL),0) sin_imputar FROM filtrado
), pagina AS (
 SELECT * FROM filtrado ORDER BY "fechaOperacion" DESC,"claveFila" DESC
 LIMIT (SELECT tamano FROM f) OFFSET (SELECT (pagina-1)*tamano FROM f)
)
SELECT jsonb_build_object('pagina',f.pagina,'tamano',f.tamano,'total',s.total,
 'paginas',greatest(1,ceil(s.total::numeric/f.tamano)::int),
 'items',coalesce((SELECT jsonb_agg(to_jsonb(p) ORDER BY p."fechaOperacion" DESC,p."claveFila" DESC) FROM pagina p),'[]'::jsonb),
 'resumen',jsonb_build_object('confirmado',s.confirmado,'registrado',s.registrado,'anulado',s.anulado,
 'aplicado',s.aplicado,'confirmadoSinImputarFinanciamiento',s.sin_imputar),
 'cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',coalesce((SELECT jsonb_agg(nombre ORDER BY nombre) FROM (SELECT DISTINCT proyecto AS nombre FROM base WHERE proyecto IS NOT NULL) q),'[]'::jsonb),
 'monedas',coalesce((SELECT jsonb_agg(codigo ORDER BY codigo) FROM public.cfg_monedas WHERE activo),'[]'::jsonb),
 'meses',coalesce((SELECT jsonb_agg(jsonb_build_object('mes',to_char(g.mes,'MM/YYYY'),'confirmado',
 coalesce((SELECT sum(b.monto) FROM filtrado b WHERE b.estado='CONFIRMADO'
 AND (b."fechaConfirmacion" AT TIME ZONE 'America/Lima')>=g.mes
 AND (b."fechaConfirmacion" AT TIME ZONE 'America/Lima')<g.mes+interval '1 month'),0)) ORDER BY g.mes)
 FROM generate_series(date_trunc('month',now() AT TIME ZONE 'America/Lima')-interval '5 months',
 date_trunc('month',now() AT TIME ZONE 'America/Lima'),interval '1 month') g(mes)),'[]'::jsonb)
 ) INTO v_resultado FROM f CROSS JOIN resumen s;
 RETURN v_resultado;
END;
$function$;

CREATE OR REPLACE FUNCTION sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v2(p_actor bigint, p_estado character varying DEFAULT 'TODOS'::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20, p_destino character varying DEFAULT 'TODOS'::character varying,p_proyecto bigint DEFAULT NULL,p_metodo varchar DEFAULT 'TODOS',p_desde date DEFAULT NULL,p_hasta date DEFAULT NULL,p_cuenta bigint DEFAULT NULL)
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
 IF (p_proyecto IS NOT NULL AND p_proyecto<=0) OR (p_cuenta IS NOT NULL AND p_cuenta<=0) OR p_metodo IS NULL OR (p_metodo<>'TODOS' AND NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago WHERE codigo=p_metodo)) OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta) THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros inválidos.'; END IF;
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
      (SELECT jsonb_agg(jsonb_build_object('idCuota',d.id_cuota,'numero',cu.numero_cuota,'monto',d.monto) ORDER BY cu.numero_cuota) FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d JOIN public.pag_cuotas cu USING(id_cuota) JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS cuotas,
      (SELECT jsonb_agg(jsonb_build_object('idArchivo',a.id_archivo,'nombre',a.nombre) ORDER BY a.posicion) FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS archivos,
      (SELECT g.id_cuenta FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS id_cuenta_declarada,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)) AS cuenta_receptora,
      coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0) AS monto_aplicado,
      EXISTS(SELECT 1 FROM public.fin_movimientos fm JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero) WHERE fm.id_pago=p.id_pago AND em.codigo='CONFIRMADO') AS conciliado,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      COALESCE(titular.nombre_cliente,'') AS nombre_cliente,
      COALESCE(obj.archivo_presente,false) AND coalesce((SELECT sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(g.id_carga) FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher),true) AS archivo_disponible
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
   WHERE v.activo=true AND (p_proyecto IS NULL OR ip.id_proyecto=p_proyecto) AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde) AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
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
      (SELECT jsonb_agg(jsonb_build_object('idCuota',d.id_cuota,'numero',cu.numero_cuota,'monto',d.monto) ORDER BY cu.numero_cuota) FROM sgi_finanzas_privado.pag_cobros_cuotas_destinos_v2 d JOIN public.pag_cuotas cu USING(id_cuota) JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS cuotas,
      (SELECT jsonb_agg(jsonb_build_object('idArchivo',a.id_archivo,'nombre',a.nombre) ORDER BY a.posicion) FROM sgi_finanzas_privado.pag_cobros_cuotas_archivos_v2 a JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS archivos,
      (SELECT g.id_cuenta FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher) AS id_cuenta_declarada,sgi_finanzas_privado.fn_fin_nombre_cuenta_v3(sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)) AS cuenta_receptora,
      coalesce((SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a WHERE a.id_pago=p.id_pago AND a.activo),0) AS monto_aplicado,
      EXISTS(SELECT 1 FROM public.fin_movimientos fm JOIN public.cfg_estados_movimiento_financiero em USING(id_estado_movimiento_financiero) WHERE fm.id_pago=p.id_pago AND em.codigo='CONFIRMADO') AS conciliado,
      v.numero_version,v.nombre_archivo_original AS nombre_archivo,
      v.tipo_mime,v.tamanio_bytes,v.fecha_carga,v.fecha_validacion,
      v.motivo_rechazo,v.observaciones_validacion,
      coalesce(titular.nombre_cliente,'') AS nombre_cliente,
      coalesce(obj.archivo_presente,false) AND coalesce((SELECT sgi_finanzas_privado.fn_fin_cuotas_archivos_ok_v2(g.id_carga) FROM sgi_finanzas_privado.pag_cobros_cuotas_grupos_v2 g JOIN public.pag_cargas_voucher_cuota cc USING(id_carga) WHERE cc.id_voucher=v.id_voucher),true) AS archivo_disponible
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
   WHERE v.activo=true AND (p_proyecto IS NULL OR ip.id_proyecto=p_proyecto) AND (p_metodo='TODOS' OR mp.codigo=p_metodo) AND (p_desde IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date>=p_desde) AND (p_hasta IS NULL OR (v.fecha_carga AT TIME ZONE 'America/Lima')::date<=p_hasta) AND (p_cuenta IS NULL OR sgi_finanzas_privado.fn_fin_cuenta_pago_v3(p.id_pago)=p_cuenta)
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
   'cuentasFiltro',sgi_finanzas_privado.fn_fin_catalogo_cuentas_v3(),'proyectos',(SELECT coalesce(jsonb_agg(jsonb_build_object('id',pr.id_proyecto,'nombre',pr.nombre) ORDER BY pr.nombre),'[]'::jsonb) FROM public.inm_proyectos pr),'items',v_items,'total',v_total,'pagina',p_pagina,'tamano',p_tamano,
   'paginas',greatest(1,ceil(v_total::numeric/p_tamano)::integer));
END;
$function$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v2(bigint,varchar,integer,integer,bigint,varchar,varchar,date,date,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_ventas_cobros_filtros_v2(bigint,varchar,integer,integer,bigint,varchar,varchar,date,date,bigint) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_vouchers_separacion_filtros_v3(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_vouchers_separacion_filtros_v3(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint,bigint) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_conciliaciones_separacion_filtros_v3(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_conciliaciones_separacion_filtros_v3(bigint,varchar,varchar,integer,integer,varchar,date,date,bigint,bigint) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_historial_cobros_v2(bigint,text,text,text,date,date,text,text,integer,integer,text,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_historial_cobros_v2(bigint,text,text,text,date,date,text,text,integer,integer,text,bigint) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v2(bigint,varchar,varchar,integer,integer,varchar,bigint,varchar,date,date,bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_listar_vouchers_destino_v2(bigint,varchar,varchar,integer,integer,varchar,bigint,varchar,date,date,bigint) TO sigi_app_user,sgi_backend_user;
COMMIT;
