-- 201: Propuesta de liquidacion financiera por expediente.
-- No confirma una devolucion, no aplica penalidades y no crea movimientos.
BEGIN;
CREATE TABLE public.crm_anulaciones_liquidaciones (
 id_solicitud bigint PRIMARY KEY REFERENCES public.crm_solicitudes_anulacion(id_solicitud) ON DELETE RESTRICT,
 recibido numeric(16,2) NOT NULL CHECK(recibido>=0),
 devolucion numeric(16,2) NOT NULL CHECK(devolucion>=0),
 retencion numeric(16,2) NOT NULL CHECK(retencion>=0),
 moneda varchar(10) NOT NULL,
 sustento text NOT NULL CHECK(length(btrim(sustento)) BETWEEN 40 AND 2000),
 huella text NOT NULL,
 id_revisor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario) ON DELETE RESTRICT,
 fecha timestamptz NOT NULL DEFAULT now(),
 version_expediente integer NOT NULL CHECK(version_expediente>0),
 CHECK(recibido=devolucion+retencion)
);
ALTER TABLE public.crm_anulaciones_liquidaciones ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON TABLE public.crm_anulaciones_liquidaciones FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user;
CREATE FUNCTION public.sp_crm_proponer_liquidacion_anulacion_v1(p_actor bigint,p_solicitud bigint,p_version integer,p_devolucion numeric,p_retencion numeric,p_sustento text)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $$
DECLARE s public.crm_solicitudes_anulacion%ROWTYPE; resumen jsonb; recibido numeric; moneda text; sustento text:=btrim(coalesce(p_sustento,'')); previo jsonb; propuesta jsonb;
BEGIN
 IF p_actor IS NULL OR p_actor<=0 OR p_solicitud IS NULL OR p_solicitud<=0 OR p_version IS NULL OR p_version<=0 OR p_devolucion IS NULL OR p_retencion IS NULL OR p_devolucion<0 OR p_retencion<0 OR p_devolucion>99999999999999.99 OR p_retencion>99999999999999.99 OR p_devolucion<>round(p_devolucion,2) OR p_retencion<>round(p_retencion,2) OR length(sustento) NOT BETWEEN 40 AND 2000 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Indique montos válidos de devolución y retención y sustento de 40 a 2000 caracteres.'; END IF;
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.reject'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere revisión financiera independiente.'; END IF;
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'SOLICITUD_NO_EXISTE|No existe el expediente.'; END IF;
 IF s.version<>p_version OR s.estado<>'PENDIENTE_FINANZAS' THEN RAISE EXCEPTION 'VERSION_DESACTUALIZADA|El expediente no está en revisión financiera vigente.'; END IF;
 IF p_actor=s.id_usuario_solicitante OR EXISTS(SELECT 1 FROM public.crm_anulaciones_revisiones WHERE id_solicitud=s.id_solicitud AND tipo_revision='LEGAL' AND id_usuario_revisor=p_actor) OR NOT coalesce(public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,s.tipo_operacion,coalesce(s.id_venta,s.id_reserva)),false) THEN RAISE EXCEPTION 'DENEGADO|El revisor no es independiente o no tiene alcance.'; END IF;
 resumen:=public.fn_crm_resumen_financiero_anulacion_v1(s.tipo_operacion,coalesce(s.id_venta,s.id_reserva));
 recibido:=(resumen->>'importeConfirmado')::numeric; moneda:=resumen->>'moneda';
 IF moneda IS NULL OR recibido<=0 OR recibido IS DISTINCT FROM (resumen->>'importeConciliado')::numeric OR (resumen->>'importeEnRevision')::numeric>0 OR (resumen->>'declaracionesPendientes')::bigint>0 OR (resumen->>'desglosesPendientes')::bigint>0 THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Concilie primero todos los cobros y resuelva los comprobantes pendientes.'; END IF;
 IF p_devolucion+p_retencion<>recibido THEN RAISE EXCEPTION 'DATOS_INVALIDOS|La suma de devolución y retención debe coincidir con el dinero confirmado y conciliado.'; END IF;
 SELECT to_jsonb(l)-'huella' INTO previo FROM public.crm_anulaciones_liquidaciones l WHERE id_solicitud=s.id_solicitud;
 INSERT INTO public.crm_anulaciones_liquidaciones(id_solicitud,recibido,devolucion,retencion,moneda,sustento,huella,id_revisor,version_expediente)
 VALUES(s.id_solicitud,recibido,p_devolucion,p_retencion,moneda,sustento,resumen->>'huella',p_actor,s.version+1)
 ON CONFLICT(id_solicitud) DO UPDATE SET recibido=excluded.recibido,devolucion=excluded.devolucion,retencion=excluded.retencion,moneda=excluded.moneda,sustento=excluded.sustento,huella=excluded.huella,id_revisor=excluded.id_revisor,fecha=now(),version_expediente=excluded.version_expediente;
 propuesta:=jsonb_build_object('recibido',recibido,'devolucion',p_devolucion,'retencion',p_retencion,'moneda',moneda,'estado','PROPUESTA');
 UPDATE public.crm_solicitudes_anulacion SET version=version+1,fecha_actualizacion=now() WHERE id_solicitud=s.id_solicitud;
 INSERT INTO public.crm_anulaciones_historial(id_solicitud,tipo_operacion,id_reserva,id_venta,evento,origen,id_usuario_actor,motivo,estados_antes,estados_despues,impacto_financiero,detalles)
 VALUES(s.id_solicitud,s.tipo_operacion,s.id_reserva,s.id_venta,'LIQUIDACION_PROPUESTA','USUARIO',p_actor,sustento,jsonb_build_object('solicitud',s.estado,'propuesta',previo),jsonb_build_object('solicitud',s.estado,'propuesta',propuesta),resumen-'huella',jsonb_build_object('ejecucionRealizada',false,'movimientoGenerado',false));
 RETURN jsonb_build_object('success',true,'idSolicitud',s.id_solicitud,'estadoSolicitud',s.estado,'version',s.version+1,'mensaje','Propuesta registrada. No autoriza ni acredita devolución o retención.');
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_proponer_liquidacion_anulacion_v1(bigint,bigint,integer,numeric,numeric,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_crm_proponer_liquidacion_anulacion_v1(bigint,bigint,integer,numeric,numeric,text) TO sigi_app_user,sgi_backend_user;
CREATE OR REPLACE FUNCTION public.sp_crm_listar_solicitudes_anulacion_v1(p_actor bigint, p_tipo character varying DEFAULT NULL::character varying, p_estado character varying DEFAULT NULL::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_tipo text := upper(btrim(coalesce(p_tipo,'')));
  v_estado text := upper(btrim(coalesce(p_estado,'')));
  v_busqueda text := btrim(coalesce(p_busqueda,''));
  v_resultado jsonb;
BEGIN
  IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(
       p_actor,'annulments.view'::varchar),false) THEN
    RAISE EXCEPTION 'DENEGADO|No tiene permiso para ver Anulaciones.';
  END IF;

  IF v_tipo NOT IN ('','VENTA','SEPARACION')
    OR v_estado NOT IN (
       '','SOLICITADA','EN_REVISION','PENDIENTE_FINANZAS',
       'PENDIENTE_LEGAL','APROBADA','RECHAZADA',
       'EJECUTADA','CANCELADA')
    OR length(v_busqueda)>120
    OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 100000
    OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros o paginacion invalidos.';
  END IF;

  WITH accesibles AS (
    SELECT s.id_solicitud,s.tipo_operacion,s.id_reserva,s.id_venta,
       s.categoria_motivo,s.motivo,s.estado,s.requiere_revision_financiera,
       s.requiere_revision_legal,s.id_usuario_solicitante,
       s.id_usuario_decision,s.id_usuario_ejecucion,s.justificacion_decision,
       s.fecha_solicitud,s.fecha_decision,s.fecha_ejecucion,s.version,
       coalesce(v.codigo,r.codigo) AS codigo_operacion,
       l.codigo AS codigo_lote,pr.nombre AS proyecto,
       coalesce(tit.comprador,trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno))) AS comprador,
       s.evidencias AS evidencias
    FROM public.crm_solicitudes_anulacion s
    LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta
    LEFT JOIN public.ven_reservas r ON r.id_reserva=s.id_reserva
    LEFT JOIN public.inm_lotes l ON l.id_lote=coalesce(v.id_lote,r.id_lote)
    LEFT JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
    LEFT JOIN public.core_personas per ON per.id_persona=r.id_persona
    LEFT JOIN LATERAL (SELECT trim(concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)) comprador FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) JOIN public.core_personas p ON p.id_persona=cl.id_persona WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_cliente LIMIT 1) tit ON true
    WHERE public.fn_crm_puede_consultar_operacion_anulacion_v1(
       p_actor,s.tipo_operacion,
       CASE WHEN s.tipo_operacion='VENTA' THEN s.id_venta ELSE s.id_reserva END
    )
  ), filtradas AS (
    SELECT a.* FROM accesibles a
    WHERE (v_tipo='' OR a.tipo_operacion=v_tipo)
      AND (v_estado='' OR a.estado=v_estado)
      AND (
        v_busqueda=''
        OR a.codigo_operacion ILIKE '%'||v_busqueda||'%'
        OR a.codigo_lote ILIKE '%'||v_busqueda||'%'
        OR a.comprador ILIKE '%'||v_busqueda||'%'
        OR a.proyecto ILIKE '%'||v_busqueda||'%'
        OR a.motivo ILIKE '%'||v_busqueda||'%'
        OR a.id_solicitud::text=v_busqueda
      )
  ), pagina AS (
    SELECT * FROM filtradas
    ORDER BY fecha_solicitud DESC,id_solicitud DESC
    LIMIT p_tamano OFFSET ((p_pagina-1)*p_tamano)
  )
  SELECT jsonb_build_object(
    'items',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'idSolicitud',x.id_solicitud,
        'tipoOperacion',x.tipo_operacion,
        'idOperacion',coalesce(x.id_venta,x.id_reserva),
        'codigoOperacion',x.codigo_operacion,
        'codigoLote',x.codigo_lote,'comprador',nullif(x.comprador,''),'proyecto',x.proyecto,
        'origen',CASE WHEN x.id_usuario_solicitante IS NULL THEN 'SISTEMA' ELSE 'USUARIO' END,
        'mora',CASE WHEN x.categoria_motivo='MORA_TRES_CUOTAS' THEN x.evidencias->0 ELSE NULL END,
        'resumenFinanciero',public.fn_crm_resumen_financiero_anulacion_v1(x.tipo_operacion,coalesce(x.id_venta,x.id_reserva))-'huella',
        'liquidacion',(SELECT jsonb_build_object('recibido',l.recibido,'devolucion',l.devolucion,'retencion',l.retencion,'moneda',l.moneda,'sustento',l.sustento,'fecha',l.fecha,'estado','PROPUESTA','vigente',l.huella=public.fn_crm_resumen_financiero_anulacion_v1(x.tipo_operacion,coalesce(x.id_venta,x.id_reserva))->>'huella') FROM public.crm_anulaciones_liquidaciones l WHERE l.id_solicitud=x.id_solicitud),
        'categoriaMotivo',x.categoria_motivo,
        'motivo',x.motivo,
        'estado',x.estado,
        'requiereRevisionFinanciera',x.requiere_revision_financiera,
        'requiereRevisionLegal',x.requiere_revision_legal,
        'idUsuarioSolicitante',x.id_usuario_solicitante,
        'idUsuarioDecision',x.id_usuario_decision,
        'idUsuarioEjecucion',x.id_usuario_ejecucion,
        'justificacionDecision',x.justificacion_decision,
        'fechaSolicitud',x.fecha_solicitud,
        'fechaDecision',x.fecha_decision,
        'fechaEjecucion',x.fecha_ejecucion,
        'version',x.version
      ) ORDER BY x.fecha_solicitud DESC,x.id_solicitud DESC)
      FROM pagina x
    ),'[]'::jsonb),
    'indicadores',(SELECT jsonb_build_object('abiertas',count(*) FILTER(WHERE estado IN ('SOLICITADA','EN_REVISION','PENDIENTE_FINANZAS','PENDIENTE_LEGAL','APROBADA')),'finanzas',count(*) FILTER(WHERE estado='PENDIENTE_FINANZAS'),'legal',count(*) FILTER(WHERE estado='PENDIENTE_LEGAL'),'ejecutadas',count(*) FILTER(WHERE estado='EJECUTADA')) FROM accesibles),
    'total',(SELECT count(*) FROM filtradas),
    'pagina',p_pagina,
    'tamano',p_tamano,
    'paginas',ceil((SELECT count(*) FROM filtradas)::numeric/p_tamano)::integer
  ) INTO v_resultado;

  RETURN v_resultado;
END;
$function$;
CREATE OR REPLACE FUNCTION public.sp_crm_listar_solicitudes_anulacion_v2(p_actor bigint, p_tipo character varying DEFAULT NULL::character varying, p_estado character varying DEFAULT NULL::character varying, p_busqueda character varying DEFAULT NULL::character varying, p_pagina integer DEFAULT 1, p_tamano integer DEFAULT 20,p_proyecto text DEFAULT NULL,p_origen varchar DEFAULT NULL,p_categoria varchar DEFAULT NULL,p_desde date DEFAULT NULL,p_hasta date DEFAULT NULL)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
  v_tipo text := upper(btrim(coalesce(p_tipo,'')));
  v_estado text := upper(btrim(coalesce(p_estado,'')));
  v_busqueda text := btrim(coalesce(p_busqueda,''));
  v_resultado jsonb;
BEGIN
  IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(
       p_actor,'annulments.view'::varchar),false) THEN
    RAISE EXCEPTION 'DENEGADO|No tiene permiso para ver Anulaciones.';
  END IF;

  IF v_tipo NOT IN ('','VENTA','SEPARACION')
    OR v_estado NOT IN (
       '','SOLICITADA','EN_REVISION','PENDIENTE_FINANZAS',
       'PENDIENTE_LEGAL','APROBADA','RECHAZADA',
       'EJECUTADA','CANCELADA')
    OR length(v_busqueda)>120
    OR length(coalesce(p_proyecto,''))>150
    OR coalesce(p_origen,'') NOT IN ('','USUARIO','SISTEMA')
    OR coalesce(p_categoria,'') NOT IN ('','DESISTIMIENTO_CLIENTE','MUTUO_ACUERDO','ERROR_COMERCIAL','INCUMPLIMIENTO','OTRO','PLAZO_VENCIDO','MORA_TRES_CUOTAS')
    OR (p_desde IS NOT NULL AND p_hasta IS NOT NULL AND p_desde>p_hasta)
    OR p_pagina IS NULL OR p_pagina NOT BETWEEN 1 AND 100000
    OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 100 THEN
    RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros o paginacion invalidos.';
  END IF;

  WITH accesibles AS (
    SELECT s.id_solicitud,s.tipo_operacion,s.id_reserva,s.id_venta,
       s.categoria_motivo,s.motivo,s.estado,s.requiere_revision_financiera,
       s.requiere_revision_legal,s.id_usuario_solicitante,
       s.id_usuario_decision,s.id_usuario_ejecucion,s.justificacion_decision,
       s.fecha_solicitud,s.fecha_decision,s.fecha_ejecucion,s.version,
       coalesce(v.codigo,r.codigo) AS codigo_operacion,
       l.codigo AS codigo_lote,pr.nombre AS proyecto,
       coalesce(tit.comprador,trim(concat_ws(' ',per.nombres,per.apellido_paterno,per.apellido_materno))) AS comprador,
       s.evidencias AS evidencias
    FROM public.crm_solicitudes_anulacion s
    LEFT JOIN public.ven_ventas v ON v.id_venta=s.id_venta
    LEFT JOIN public.ven_reservas r ON r.id_reserva=s.id_reserva
    LEFT JOIN public.inm_lotes l ON l.id_lote=coalesce(v.id_lote,r.id_lote)
    LEFT JOIN public.inm_proyectos pr ON pr.id_proyecto=l.id_proyecto
    LEFT JOIN public.core_personas per ON per.id_persona=r.id_persona
    LEFT JOIN LATERAL (SELECT trim(concat_ws(' ',p.nombres,p.apellido_paterno,p.apellido_materno)) comprador FROM public.ven_ventas_clientes vc JOIN public.crm_clientes cl USING(id_cliente) JOIN public.core_personas p ON p.id_persona=cl.id_persona WHERE vc.id_venta=v.id_venta AND vc.titular ORDER BY vc.id_cliente LIMIT 1) tit ON true
    WHERE public.fn_crm_puede_consultar_operacion_anulacion_v1(
       p_actor,s.tipo_operacion,
       CASE WHEN s.tipo_operacion='VENTA' THEN s.id_venta ELSE s.id_reserva END
    )
  ), filtradas AS (
    SELECT a.* FROM accesibles a
    WHERE (v_tipo='' OR a.tipo_operacion=v_tipo)
      AND (v_estado='' OR a.estado=v_estado)
      AND (coalesce(p_proyecto,'')='' OR a.proyecto=p_proyecto)
      AND (coalesce(p_origen,'')='' OR (p_origen='SISTEMA' AND a.id_usuario_solicitante IS NULL) OR (p_origen='USUARIO' AND a.id_usuario_solicitante IS NOT NULL))
      AND (coalesce(p_categoria,'')='' OR a.categoria_motivo=p_categoria)
      AND (p_desde IS NULL OR (a.fecha_solicitud AT TIME ZONE 'America/Lima')::date>=p_desde)
      AND (p_hasta IS NULL OR (a.fecha_solicitud AT TIME ZONE 'America/Lima')::date<=p_hasta)
      AND (
        v_busqueda=''
        OR a.codigo_operacion ILIKE '%'||v_busqueda||'%'
        OR a.codigo_lote ILIKE '%'||v_busqueda||'%'
        OR a.comprador ILIKE '%'||v_busqueda||'%'
        OR a.proyecto ILIKE '%'||v_busqueda||'%'
        OR a.motivo ILIKE '%'||v_busqueda||'%'
        OR a.id_solicitud::text=v_busqueda
      )
  ), pagina AS (
    SELECT * FROM filtradas
    ORDER BY fecha_solicitud DESC,id_solicitud DESC
    LIMIT p_tamano OFFSET ((p_pagina-1)*p_tamano)
  )
  SELECT jsonb_build_object(
    'items',coalesce((
      SELECT jsonb_agg(jsonb_build_object(
        'idSolicitud',x.id_solicitud,
        'tipoOperacion',x.tipo_operacion,
        'idOperacion',coalesce(x.id_venta,x.id_reserva),
        'codigoOperacion',x.codigo_operacion,
        'codigoLote',x.codigo_lote,'comprador',nullif(x.comprador,''),'proyecto',x.proyecto,
        'origen',CASE WHEN x.id_usuario_solicitante IS NULL THEN 'SISTEMA' ELSE 'USUARIO' END,
        'mora',CASE WHEN x.categoria_motivo='MORA_TRES_CUOTAS' THEN x.evidencias->0 ELSE NULL END,
        'resumenFinanciero',public.fn_crm_resumen_financiero_anulacion_v1(x.tipo_operacion,coalesce(x.id_venta,x.id_reserva))-'huella',
        'liquidacion',(SELECT jsonb_build_object('recibido',l.recibido,'devolucion',l.devolucion,'retencion',l.retencion,'moneda',l.moneda,'sustento',l.sustento,'fecha',l.fecha,'estado','PROPUESTA','vigente',l.huella=public.fn_crm_resumen_financiero_anulacion_v1(x.tipo_operacion,coalesce(x.id_venta,x.id_reserva))->>'huella') FROM public.crm_anulaciones_liquidaciones l WHERE l.id_solicitud=x.id_solicitud),
        'categoriaMotivo',x.categoria_motivo,
        'motivo',x.motivo,
        'estado',x.estado,
        'requiereRevisionFinanciera',x.requiere_revision_financiera,
        'requiereRevisionLegal',x.requiere_revision_legal,
        'idUsuarioSolicitante',x.id_usuario_solicitante,
        'idUsuarioDecision',x.id_usuario_decision,
        'idUsuarioEjecucion',x.id_usuario_ejecucion,
        'justificacionDecision',x.justificacion_decision,
        'fechaSolicitud',x.fecha_solicitud,
        'fechaDecision',x.fecha_decision,
        'fechaEjecucion',x.fecha_ejecucion,
        'version',x.version
      ) ORDER BY x.fecha_solicitud DESC,x.id_solicitud DESC)
      FROM pagina x
    ),'[]'::jsonb),
    'indicadores',(SELECT jsonb_build_object('abiertas',count(*) FILTER(WHERE estado IN ('SOLICITADA','EN_REVISION','PENDIENTE_FINANZAS','PENDIENTE_LEGAL','APROBADA')),'finanzas',count(*) FILTER(WHERE estado='PENDIENTE_FINANZAS'),'legal',count(*) FILTER(WHERE estado='PENDIENTE_LEGAL'),'ejecutadas',count(*) FILTER(WHERE estado='EJECUTADA')) FROM accesibles),
    'proyectos',coalesce((SELECT jsonb_agg(pr.proyecto ORDER BY pr.proyecto) FROM (SELECT DISTINCT proyecto FROM accesibles WHERE proyecto IS NOT NULL) pr),'[]'::jsonb),
    'total',(SELECT count(*) FROM filtradas),
    'pagina',p_pagina,
    'tamano',p_tamano,
    'paginas',ceil((SELECT count(*) FROM filtradas)::numeric/p_tamano)::integer
  ) INTO v_resultado;

  RETURN v_resultado;
END;
$function$;
REVOKE ALL ON FUNCTION public.sp_crm_listar_solicitudes_anulacion_v2(bigint,varchar,varchar,varchar,integer,integer,text,varchar,varchar,date,date) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_crm_listar_solicitudes_anulacion_v2(bigint,varchar,varchar,varchar,integer,integer,text,varchar,varchar,date,date) TO sigi_app_user,sgi_backend_user;
COMMIT;
