-- 188: subsanación comercial auditable y separación de iniciales históricas.
-- Requiere 183, 186 y 187. No elimina archivos ni modifica importes financieros.
BEGIN;
ALTER TABLE public.ven_ventas ADD COLUMN validacion_previa_requerida boolean NOT NULL DEFAULT false;
UPDATE public.ven_ventas v SET validacion_previa_requerida=true
 FROM public.cfg_estados_venta e WHERE e.id_estado_venta=v.id_estado_venta AND e.codigo='PENDIENTE';
ALTER TABLE public.ven_ventas ALTER COLUMN validacion_previa_requerida SET DEFAULT true;

CREATE TABLE sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 (
 id_carga uuid PRIMARY KEY DEFAULT gen_random_uuid(),
 id_venta bigint NOT NULL REFERENCES public.ven_ventas(id_venta),
 id_observacion uuid NOT NULL REFERENCES sgi_finanzas_privado.venta_observaciones_v1(id_observacion),
 id_comprobante bigint,
 id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 clave_archivo text NOT NULL UNIQUE,
 nombre_archivo varchar NOT NULL,
 tipo_mime varchar NOT NULL CHECK(tipo_mime IN ('application/pdf','image/jpeg','image/png','image/webp')),
 tamanio_bytes bigint NOT NULL CHECK(tamanio_bytes BETWEEN 1 AND 5242880),
 numero_operacion varchar(80),
 creado_en timestamptz NOT NULL DEFAULT now(),
 expira_en timestamptz NOT NULL DEFAULT now()+interval '15 minutes',
 finalizado_en timestamptz,
 comprobante_anterior jsonb,
 referencia_anterior text,
 id_comprobante_resultado bigint REFERENCES public.ven_ventas_comprobantes(id_comprobante),
 CHECK((finalizado_en IS NULL AND id_comprobante_resultado IS NULL) OR
       (finalizado_en IS NOT NULL AND id_comprobante_resultado IS NOT NULL))
);
CREATE UNIQUE INDEX venta_subsanacion_observacion_final_v1 ON sgi_finanzas_privado.venta_subsanaciones_comerciales_v1(id_observacion)
 WHERE finalizado_en IS NOT NULL;
CREATE INDEX venta_subsanacion_venta_idx_v1 ON sgi_finanzas_privado.venta_subsanaciones_comerciales_v1(id_venta,finalizado_en);
ALTER TABLE sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

-- Sólo la última observación de cada comprobante (o del expediente sin archivo).
-- Una corrección posterior resuelve las observaciones anteriores del mismo soporte.
CREATE FUNCTION sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(p_venta bigint)
RETURNS TABLE(id_observacion uuid,id_comprobante bigint,id_desglose bigint,motivo text,fecha timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
 WITH ultimas AS (
 SELECT DISTINCT ON (o.id_comprobante) o.id_observacion,o.id_comprobante,o.id_desglose,o.motivo,o.observado_en
 FROM sgi_finanzas_privado.venta_observaciones_v1 o
 WHERE o.id_venta=p_venta AND o.observado_en IS NOT NULL
 ORDER BY o.id_comprobante,o.observado_en DESC,o.id_observacion DESC
 )
 SELECT o.id_observacion,o.id_comprobante,o.id_desglose,o.motivo,o.observado_en FROM ultimas o
 WHERE NOT EXISTS(SELECT 1 FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 s
 WHERE s.id_venta=p_venta AND s.id_observacion=o.id_observacion AND s.finalizado_en IS NOT NULL)
$fn$;

CREATE FUNCTION sgi_finanzas_privado.fn_crm_puede_subsanar_venta_v1(p_actor bigint,p_venta bigint)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
 SELECT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'sales.create'::varchar),false)
 AND coalesce(public.fn_crm_puede_consultar_venta_v1(p_actor,p_venta),false)
 AND EXISTS(SELECT 1 FROM public.ven_ventas_clientes vc
 JOIN public.crm_clientes cl USING(id_cliente) JOIN public.crm_prospectos pr ON pr.id_persona=cl.id_persona
 WHERE vc.id_venta=p_venta AND vc.titular AND public.fn_crm_puede_consultar_prospecto(p_actor,pr.id_prospecto))
$fn$;

CREATE FUNCTION sgi_finanzas_privado.sp_crm_subsanaciones_venta_v1(p_actor bigint,p_venta bigint)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
DECLARE r jsonb;
BEGIN
 IF NOT sgi_finanzas_privado.fn_crm_puede_subsanar_venta_v1(p_actor,p_venta)
 THEN RAISE EXCEPTION 'DENEGADO|No tiene acceso comercial a esta venta.'; END IF;
 SELECT jsonb_build_object('metodo',mp.codigo,'items',coalesce((
 SELECT jsonb_agg(jsonb_build_object('idObservacion',o.id_observacion,'idComprobante',o.id_comprobante,
 'motivo',o.motivo,'fecha',o.fecha,'nombreArchivo',c.nombre_archivo,
 'referencia',coalesce(d.numero_operacion,m.numero_operacion)) ORDER BY o.fecha DESC)
 FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(p_venta) o
 LEFT JOIN public.ven_ventas_comprobantes c ON c.id_comprobante=o.id_comprobante AND c.id_venta=p_venta
 LEFT JOIN public.fin_ventas_desglose_comprobantes_v1 d ON d.id_comprobante=c.id_comprobante AND d.id_venta=p_venta
 WHERE (o.id_comprobante IS NULL AND NOT EXISTS(SELECT 1 FROM public.ven_ventas_comprobantes c2 WHERE c2.id_venta=p_venta))
 OR (c.estado_revision='PENDIENTE' AND (d.id_desglose IS NULL OR d.estado='OBSERVADO'))
 ),'[]'::jsonb))
 INTO r FROM public.ven_ventas_medios_pago m JOIN public.cfg_metodos_pago mp USING(id_metodo_pago)
 WHERE m.id_venta=p_venta AND m.estado_revision='PENDIENTE' AND m.monto_pendiente_revision>0
 AND sgi_finanzas_privado.fn_fin_venta_admite_revision_v1(p_venta);
 RETURN coalesce(r,jsonb_build_object('metodo',null,'items','[]'::jsonb));
END $fn$;

CREATE FUNCTION sgi_finanzas_privado.sp_crm_preparar_subsanacion_venta_v2(
 p_actor bigint,p_venta bigint,p_observacion uuid,p_nombre varchar,p_mime varchar,p_tamano bigint,p_ref varchar)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
DECLARE ctx jsonb; item jsonb; v_id uuid:=gen_random_uuid(); prospecto bigint; lote bigint; clave text; ref text:=nullif(btrim(p_ref),'');
BEGIN
 IF p_observacion IS NULL OR length(btrim(coalesce(p_nombre,''))) NOT BETWEEN 1 AND 255
 OR p_nombre ~ '[[:cntrl:]/]' OR strpos(p_nombre,chr(92))>0
 OR p_mime IS NULL OR p_mime NOT IN ('application/pdf','image/jpeg','image/png','image/webp')
 OR p_tamano IS NULL OR p_tamano NOT BETWEEN 1 AND 5242880 OR length(coalesce(ref,''))>80
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Comprobante o referencia inválidos.'; END IF;
 IF NOT sgi_finanzas_privado.fn_crm_puede_subsanar_venta_v1(p_actor,p_venta)
 THEN RAISE EXCEPTION 'DENEGADO|No tiene acceso comercial a esta venta.'; END IF;
 PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=p_venta FOR UPDATE;
 ctx:=sgi_finanzas_privado.sp_crm_subsanaciones_venta_v1(p_actor,p_venta);
 SELECT i INTO item FROM jsonb_array_elements(ctx->'items') i WHERE i->>'idObservacion'=p_observacion::text;
 IF item IS NULL THEN RAISE EXCEPTION 'SUBSANACION_NO_APTA|La observación ya no admite corrección.'; END IF;
 IF ctx->>'metodo'='EFECTIVO' THEN ref:=NULL;
 ELSIF length(coalesce(ref,''))<4 THEN RAISE EXCEPTION 'REFERENCIA_OBLIGATORIA|Indique la referencia correcta.'; END IF;
 SELECT pr.id_prospecto,v.id_lote INTO prospecto,lote FROM public.ven_ventas v
 JOIN public.ven_ventas_clientes vc ON vc.id_venta=v.id_venta AND vc.titular
 JOIN public.crm_clientes cl USING(id_cliente) JOIN public.crm_prospectos pr ON pr.id_persona=cl.id_persona
 WHERE v.id_venta=p_venta AND public.fn_crm_puede_consultar_prospecto(p_actor,pr.id_prospecto)
 ORDER BY pr.id_prospecto DESC LIMIT 1;
 IF prospecto IS NULL THEN RAISE EXCEPTION 'DENEGADO|Sin titular de su cartera.'; END IF;
 clave:='ventas/p-'||prospecto||'/l-'||lote||'/'||v_id||'.'||CASE p_mime WHEN 'application/pdf' THEN 'pdf' WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/png' THEN 'png' ELSE 'webp' END;
 INSERT INTO sgi_finanzas_privado.venta_subsanaciones_comerciales_v1(id_carga,id_venta,id_observacion,id_comprobante,id_actor,clave_archivo,nombre_archivo,tipo_mime,tamanio_bytes,numero_operacion)
 VALUES(v_id,p_venta,p_observacion,(item->>'idComprobante')::bigint,p_actor,clave,btrim(p_nombre),p_mime,p_tamano,ref);
 RETURN jsonb_build_object('idCarga',v_id,'bucket','vouchers-ventas-private','claveArchivo',clave,'tipoMime',p_mime,'maxBytes',5242880,'expiresInSeconds',900);
END $fn$;

CREATE FUNCTION sgi_finanzas_privado.sp_crm_confirmar_subsanacion_venta_v2(p_actor bigint,p_carga uuid)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
DECLARE r sgi_finanzas_privado.venta_subsanaciones_comerciales_v1%ROWTYPE; ctx jsonb; previo jsonb; referencia text; resultado bigint; desglose record;
BEGIN
 SELECT * INTO r FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 WHERE id_carga=p_carga;
 IF NOT FOUND OR r.id_actor IS DISTINCT FROM p_actor OR NOT sgi_finanzas_privado.fn_crm_puede_subsanar_venta_v1(p_actor,r.id_venta)
 THEN RAISE EXCEPTION 'DENEGADO|Carga ajena o inexistente.'; END IF;
 PERFORM 1 FROM public.ven_ventas_medios_pago WHERE id_venta=r.id_venta FOR UPDATE;
 SELECT * INTO r FROM sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 WHERE id_carga=p_carga FOR UPDATE;
 IF r.finalizado_en IS NOT NULL THEN RETURN jsonb_build_object('idVenta',r.id_venta,'idComprobante',r.id_comprobante_resultado,'estadoRevision','PENDIENTE','reutilizado',true); END IF;
 IF r.expira_en<now() THEN RAISE EXCEPTION 'CARGA_EXPIRADA|Prepare otra carga.'; END IF;
 ctx:=sgi_finanzas_privado.sp_crm_subsanaciones_venta_v1(p_actor,r.id_venta);
 IF NOT EXISTS(SELECT 1 FROM jsonb_array_elements(ctx->'items') i WHERE i->>'idObservacion'=r.id_observacion::text
 AND (i->>'idComprobante')::bigint IS NOT DISTINCT FROM r.id_comprobante)
 THEN RAISE EXCEPTION 'SUBSANACION_NO_APTA|La observación cambió; vuelva a consultar.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects o WHERE o.bucket_id='vouchers-ventas-private' AND o.name=r.clave_archivo
 AND o.archived_at IS NULL AND o.is_delete_marker=false AND lower(coalesce(o.metadata->>'mimetype',''))=r.tipo_mime
 AND coalesce((o.metadata->>'size')::bigint,0)=r.tamanio_bytes)
 THEN RAISE EXCEPTION 'ARCHIVO_NO_VERIFICABLE|No se completó la carga privada.'; END IF;
 IF r.id_comprobante IS NULL THEN
   SELECT numero_operacion INTO referencia FROM public.ven_ventas_medios_pago WHERE id_venta=r.id_venta;
   INSERT INTO public.ven_ventas_comprobantes(id_venta,clave_archivo,nombre_archivo,tipo_mime,tamanio_bytes,estado_revision)
   VALUES(r.id_venta,r.clave_archivo,r.nombre_archivo,r.tipo_mime,r.tamanio_bytes,'PENDIENTE') RETURNING id_comprobante INTO resultado;
   UPDATE public.ven_ventas_medios_pago SET numero_operacion=r.numero_operacion WHERE id_venta=r.id_venta;
 ELSE
   SELECT to_jsonb(c) INTO previo FROM public.ven_ventas_comprobantes c WHERE c.id_venta=r.id_venta AND c.id_comprobante=r.id_comprobante AND c.estado_revision='PENDIENTE' FOR UPDATE;
   IF NOT FOUND THEN RAISE EXCEPTION 'SUBSANACION_NO_APTA|No se puede reemplazar un comprobante aprobado.'; END IF;
   SELECT d.* INTO desglose FROM public.fin_ventas_desglose_comprobantes_v1 d WHERE d.id_venta=r.id_venta AND d.id_comprobante=r.id_comprobante FOR UPDATE;
   IF FOUND THEN
     IF desglose.estado<>'OBSERVADO' OR desglose.id_pago IS NOT NULL THEN RAISE EXCEPTION 'SUBSANACION_NO_APTA|El abono no está observado.'; END IF;
     referencia:=desglose.numero_operacion;
     IF r.numero_operacion IS NOT NULL AND EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 d
        WHERE d.id_venta=r.id_venta AND d.id_desglose<>desglose.id_desglose AND lower(btrim(d.numero_operacion))=lower(r.numero_operacion))
     THEN RAISE EXCEPTION 'REFERENCIA_DUPLICADA|Otro comprobante usa esta referencia.'; END IF;
     INSERT INTO public.fin_ventas_desglose_eventos_v1(id_venta,id_comprobante,id_actor,accion,datos)
     VALUES(r.id_venta,r.id_comprobante,p_actor,'REEMPLAZAR_DESGLOSE',jsonb_build_object('evento','SUBSANACION_COMERCIAL','anterior',to_jsonb(desglose),'idCarga',p_carga));
     UPDATE public.fin_ventas_desglose_comprobantes_v1 SET estado='PENDIENTE',numero_operacion=r.numero_operacion,id_revisor=NULL,fecha_revision=NULL,motivo=NULL WHERE id_desglose=desglose.id_desglose;
   ELSIF (SELECT count(*) FROM public.ven_ventas_comprobantes WHERE id_venta=r.id_venta)=1 THEN
     SELECT numero_operacion INTO referencia FROM public.ven_ventas_medios_pago WHERE id_venta=r.id_venta;
     UPDATE public.ven_ventas_medios_pago SET numero_operacion=r.numero_operacion WHERE id_venta=r.id_venta;
   ELSE
     -- Si Gerencia reinició el desglose, la referencia se volverá a cotejar al configurarlo.
     referencia:=NULL;
   END IF;
   UPDATE public.ven_ventas_comprobantes SET clave_archivo=r.clave_archivo,nombre_archivo=r.nombre_archivo,tipo_mime=r.tipo_mime,tamanio_bytes=r.tamanio_bytes,fecha_carga=now()
   WHERE id_venta=r.id_venta AND id_comprobante=r.id_comprobante RETURNING id_comprobante INTO resultado;
 END IF;
 UPDATE sgi_finanzas_privado.venta_subsanaciones_comerciales_v1 SET finalizado_en=now(),comprobante_anterior=previo,referencia_anterior=referencia,id_comprobante_resultado=resultado WHERE id_carga=p_carga;
 RETURN jsonb_build_object('idVenta',r.id_venta,'idComprobante',resultado,'estadoRevision','PENDIENTE','reutilizado',false,'dineroConfirmado',false);
END $fn$;

-- Defensa adicional: impide aprobar por RPC antiguo sin resolver la observación.
CREATE FUNCTION sgi_finanzas_privado.trg_fin_bloquear_comprobante_observado_v1()
RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
BEGIN
 IF NEW.estado_revision='APROBADO' AND OLD.estado_revision IS DISTINCT FROM NEW.estado_revision
 AND EXISTS(SELECT 1 FROM sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(NEW.id_venta) o
   WHERE o.id_comprobante=NEW.id_comprobante OR o.id_comprobante IS NULL)
 THEN RAISE EXCEPTION 'SUBSANACION_PENDIENTE|Comercial debe subsanar la observación antes de aprobar.'; END IF;
 RETURN NEW;
END $fn$;
CREATE TRIGGER trg_fin_bloquear_comprobante_observado_v1 BEFORE UPDATE OF estado_revision ON public.ven_ventas_comprobantes
 FOR EACH ROW EXECUTE FUNCTION sgi_finanzas_privado.trg_fin_bloquear_comprobante_observado_v1();

REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_fin_observaciones_pendientes_v1(bigint),
 sgi_finanzas_privado.fn_crm_puede_subsanar_venta_v1(bigint,bigint),
 sgi_finanzas_privado.trg_fin_bloquear_comprobante_observado_v1()
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_crm_subsanaciones_venta_v1(bigint,bigint),
 sgi_finanzas_privado.sp_crm_preparar_subsanacion_venta_v2(bigint,bigint,uuid,varchar,varchar,bigint,varchar),
 sgi_finanzas_privado.sp_crm_confirmar_subsanacion_venta_v2(bigint,uuid) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_crm_subsanaciones_venta_v1(bigint,bigint),
 sgi_finanzas_privado.sp_crm_preparar_subsanacion_venta_v2(bigint,bigint,uuid,varchar,varchar,bigint,varchar),
 sgi_finanzas_privado.sp_crm_confirmar_subsanacion_venta_v2(bigint,uuid) TO sigi_app_user,sgi_backend_user;

-- Ruta antigua no autoriza a Finanzas a cargar la evidencia original.
REVOKE ALL ON FUNCTION public.sp_fin_preparar_subsanacion_venta_v1(bigint,bigint,varchar,varchar,bigint),
 public.sp_fin_confirmar_subsanacion_venta_v1(bigint,uuid) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

CREATE OR REPLACE FUNCTION public.sp_fin_opciones_registro_inicial_v1(p_actor bigint, p_busqueda character varying DEFAULT NULL::character varying, p_limite integer DEFAULT 60)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE v_items jsonb;v_metodos jsonb;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
    p_actor,'finance.create'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Sin permisos para comprobantes de inicial.'; END IF;
 IF p_limite IS NULL OR p_limite NOT BETWEEN 1 AND 100
    OR length(coalesce(p_busqueda,''))>120
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Filtros inválidos.'; END IF;
 WITH planes AS (
  SELECT pp.id_plan_pago,pp.id_venta,v.codigo AS codigo_venta,
    pp.monto_inicial AS inicial_adicional_pactada,
    pp.monto_reserva_aplicada AS reserva_ya_acreditada,
    coalesce((
      SELECT sum(a.monto_aplicado)
      FROM public.pag_aplicaciones_pago a
      JOIN public.cfg_tipos_aplicacion_pago t
        ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND t.codigo='INICIAL'
      JOIN public.pag_pagos p ON p.id_pago=a.id_pago
        AND p.id_plan_pago=pp.id_plan_pago AND p.id_venta=pp.id_venta
      JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago
        AND e.codigo='CONFIRMADO'
      WHERE a.id_plan_pago=pp.id_plan_pago AND a.id_cuota IS NULL AND a.activo
    ),0) AS inicial_abonada
  FROM public.pag_planes_pago pp
  JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
    AND ep.codigo='ACTIVO'
  JOIN public.ven_ventas v ON v.id_venta=pp.id_venta
  WHERE pp.es_vigente AND pp.monto_inicial>0 AND NOT v.validacion_previa_requerida
    AND EXISTS(SELECT 1 FROM public.ven_contratos ct
      JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
      WHERE ct.id_venta=pp.id_venta AND ct.fecha_firma IS NOT NULL
        AND ec.codigo='VIGENTE')
 )
 SELECT coalesce(jsonb_agg(to_jsonb(x) ORDER BY x.id_plan_pago),'[]'::jsonb)
 INTO v_items
 FROM (
  SELECT id_plan_pago,id_venta,codigo_venta,
    inicial_adicional_pactada,reserva_ya_acreditada,
    inicial_abonada,
    greatest(0,inicial_adicional_pactada-inicial_abonada) saldo_pendiente
  FROM planes
  WHERE inicial_adicional_pactada>inicial_abonada
    AND (coalesce(btrim(p_busqueda),'')='' OR
      codigo_venta ILIKE '%'||btrim(p_busqueda)||'%')
  ORDER BY id_plan_pago LIMIT p_limite
 ) x;
 SELECT coalesce(jsonb_agg(jsonb_build_object(
    'idMetodoPago',id_metodo_pago,'codigo',codigo,'nombre',nombre)
    ORDER BY id_metodo_pago),'[]'::jsonb)
 INTO v_metodos FROM public.cfg_metodos_pago WHERE activo;
 RETURN jsonb_build_object('items',v_items,'metodos',v_metodos);
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_fin_preparar_carga_voucher_inicial_v1(p_actor bigint, p_venta bigint, p_plan bigint, p_monto numeric, p_metodo integer, p_fecha_operacion date, p_numero_operacion character varying, p_nombre_archivo character varying, p_mime character varying, p_tamanio bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 v_id uuid:=gen_random_uuid();v_lote bigint;v_saldo numeric;v_ext varchar;
 v_clave varchar;v_numero varchar;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
    p_actor,'finance.create'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Sin permiso finance.create.'; END IF;
 IF p_venta IS NULL OR p_venta<=0 OR p_plan IS NULL OR p_plan<=0
    OR p_monto IS NULL OR p_monto<=0 OR p_monto<>round(p_monto,2)
    OR p_metodo IS NULL OR p_metodo<=0
    OR p_fecha_operacion IS NULL
    OR p_fecha_operacion>(now() AT TIME ZONE 'America/Lima')::date
    OR p_fecha_operacion<(now() AT TIME ZONE 'America/Lima')::date-365
    OR p_mime NOT IN('application/pdf','image/jpeg','image/png','image/webp')
    OR p_tamanio IS NULL OR p_tamanio NOT BETWEEN 1 AND 5242880
    OR p_nombre_archivo IS NULL OR length(btrim(p_nombre_archivo)) NOT BETWEEN 1 AND 180
    OR p_nombre_archivo ~ '[[:cntrl:]/]' OR strpos(p_nombre_archivo,chr(92))>0
    OR length(coalesce(p_numero_operacion,''))>100
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Datos del pago o archivo incorrectos.'; END IF;
 IF (p_mime='application/pdf' AND lower(p_nombre_archivo) !~ '\.pdf$')
  OR (p_mime='image/jpeg' AND lower(p_nombre_archivo) !~ '\.(jpg|jpeg)$')
  OR (p_mime='image/png' AND lower(p_nombre_archivo) !~ '\.png$')
  OR (p_mime='image/webp' AND lower(p_nombre_archivo) !~ '\.webp$')
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Extensión incompatible con MIME.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.cfg_metodos_pago
    WHERE id_metodo_pago=p_metodo AND activo)
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Método inactivo.'; END IF;

 SELECT v.id_lote,greatest(0,pp.monto_inicial-coalesce((
   SELECT sum(a.monto_aplicado) FROM public.pag_aplicaciones_pago a
   JOIN public.cfg_tipos_aplicacion_pago t
      ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago AND t.codigo='INICIAL'
   JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=pp.id_plan_pago
   JOIN public.cfg_estados_pago e ON e.id_estado_pago=p.id_estado_pago AND e.codigo='CONFIRMADO'
   WHERE a.id_plan_pago=pp.id_plan_pago AND a.id_cuota IS NULL AND a.activo
 ),0))
 INTO v_lote,v_saldo
 FROM public.pag_planes_pago pp
 JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
 JOIN public.ven_ventas v ON v.id_venta=pp.id_venta
 WHERE pp.id_plan_pago=p_plan AND pp.id_venta=p_venta
    AND pp.es_vigente AND pp.monto_inicial>0 AND ep.codigo='ACTIVO' AND NOT v.validacion_previa_requerida
    AND EXISTS(SELECT 1 FROM public.ven_contratos ct
      JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
      WHERE ct.id_venta=p_venta AND ec.codigo='VIGENTE'
        AND ct.fecha_firma IS NOT NULL);
 IF v_lote IS NULL OR v_saldo IS NULL OR p_monto>v_saldo OR v_saldo<=0
 THEN RAISE EXCEPTION 'INICIAL_NO_DISPONIBLE|No existe inicial adicional exigible.'; END IF;
 v_numero:=nullif(btrim(p_numero_operacion),'');
 v_ext:=CASE p_mime WHEN 'application/pdf' THEN 'pdf'
   WHEN 'image/jpeg' THEN 'jpg' WHEN 'image/png' THEN 'png' ELSE 'webp' END;
 v_clave:='ventas/p-'||p_venta||'/l-'||v_lote||'/'||v_id::text||'.'||v_ext;
 INSERT INTO public.pag_cargas_voucher_inicial_v1(
   id_carga,id_actor,id_venta,id_plan_pago,monto,id_metodo_pago,
   fecha_operacion,numero_operacion,nombre_archivo,tipo_mime,tamanio_bytes,
   clave_archivo,expira_en
 ) VALUES(
   v_id,p_actor,p_venta,p_plan,p_monto,p_metodo,
   p_fecha_operacion,v_numero,btrim(p_nombre_archivo),p_mime,p_tamanio,
   v_clave,now()+interval '30 minutes'
 );
 RETURN jsonb_build_object('idCarga',v_id,
   'bucket','vouchers-ventas-private','claveArchivo',v_clave,
   'tipoMime',p_mime,'maxBytes',5242880,'expiresInSeconds',1800,
   'saldoInicialAdicional',v_saldo,'destino','INICIAL');
END;
$function$;

CREATE OR REPLACE FUNCTION public.sp_fin_registrar_voucher_inicial_pendiente_v1(p_actor bigint, p_id_carga uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
DECLARE
 r public.pag_cargas_voucher_inicial_v1%ROWTYPE;
 v_estado_pago integer;v_estado_voucher integer;
 v_pago bigint;v_voucher bigint;v_moneda integer;v_saldo numeric;
BEGIN
 IF p_actor IS NULL OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(
   p_actor,'finance.create'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Sin permiso para registrar inicial.'; END IF;
 IF p_id_carga IS NULL THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Carga inválida.'; END IF;
 SELECT * INTO r FROM public.pag_cargas_voucher_inicial_v1
 WHERE id_carga=p_id_carga FOR UPDATE;
 IF NOT FOUND OR r.id_actor<>p_actor
 THEN RAISE EXCEPTION 'CARGA_NO_DISPONIBLE|Carga no autorizada.'; END IF;
 IF r.id_pago IS NOT NULL THEN
   RETURN jsonb_build_object('idPago',r.id_pago,'idVoucher',r.id_voucher,
     'destino','INICIAL','estadoPago','REGISTRADO','estadoVoucher','PENDIENTE',
     'saldoAplicado',0,'reutilizado',true);
 END IF;
 IF EXISTS(SELECT 1 FROM public.ven_ventas WHERE id_venta=r.id_venta AND validacion_previa_requerida) THEN RAISE EXCEPTION 'INICIAL_NO_DISPONIBLE|La inicial de una venta nueva se completa antes de firmar el contrato.'; END IF;
 IF r.expira_en<now()
 THEN RAISE EXCEPTION 'CARGA_EXPIRADA|La preparación de inicial ha vencido.'; END IF;
 IF NOT EXISTS(SELECT 1 FROM storage.objects o
   WHERE o.bucket_id='vouchers-ventas-private' AND o.name=r.clave_archivo
     AND o.archived_at IS NULL AND o.is_delete_marker=false
     AND lower(coalesce(o.metadata->>'mimetype',''))=r.tipo_mime
     AND coalesce((o.metadata->>'size')::bigint,0)=r.tamanio_bytes
     AND r.tamanio_bytes BETWEEN 1 AND 5242880)
 THEN RAISE EXCEPTION 'ARCHIVO_NO_EXISTE|La evidencia privada no coincide.'; END IF;

 -- Orden de bloqueo de inicial: PLAN -> PAGO (al aprobar o imputar).
 SELECT pp.id_moneda,
   greatest(0,pp.monto_inicial-coalesce((
     SELECT sum(a.monto_aplicado)
     FROM public.pag_aplicaciones_pago a
     JOIN public.cfg_tipos_aplicacion_pago t ON t.id_tipo_aplicacion_pago=a.id_tipo_aplicacion_pago
       AND t.codigo='INICIAL'
     JOIN public.pag_pagos p ON p.id_pago=a.id_pago AND p.id_plan_pago=pp.id_plan_pago
     JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago AND ep.codigo='CONFIRMADO'
     WHERE a.id_plan_pago=pp.id_plan_pago AND a.id_cuota IS NULL AND a.activo
   ),0))
 INTO v_moneda,v_saldo
 FROM public.pag_planes_pago pp
 JOIN public.cfg_estados_plan_pago ep ON ep.id_estado_plan_pago=pp.id_estado_plan_pago
 WHERE pp.id_plan_pago=r.id_plan_pago AND pp.id_venta=r.id_venta
   AND pp.es_vigente AND ep.codigo='ACTIVO'
   AND EXISTS(SELECT 1 FROM public.ven_contratos ct
     JOIN public.cfg_estados_contrato ec ON ec.id_estado_contrato=ct.id_estado_contrato
     WHERE ct.id_venta=r.id_venta AND ct.fecha_firma IS NOT NULL AND ec.codigo='VIGENTE')
 FOR UPDATE OF pp;
 IF v_moneda IS NULL OR v_saldo IS NULL OR r.monto>v_saldo
 THEN RAISE EXCEPTION 'INICIAL_NO_DISPONIBLE|La inicial cambió de estado.'; END IF;
 IF r.numero_operacion IS NOT NULL THEN
   PERFORM pg_advisory_xact_lock(hashtextextended(
     'CUOTA:'||r.id_venta||':'||r.id_metodo_pago||':'||lower(r.numero_operacion),0));
 END IF;
 IF r.numero_operacion IS NOT NULL AND EXISTS(
   SELECT 1 FROM public.pag_pagos p
   JOIN public.cfg_estados_pago ep ON ep.id_estado_pago=p.id_estado_pago
   WHERE p.id_venta=r.id_venta AND p.id_metodo_pago=r.id_metodo_pago
     AND lower(btrim(p.numero_operacion))=lower(r.numero_operacion)
     AND ep.codigo<>'ANULADO'
 ) THEN RAISE EXCEPTION 'PAGO_DUPLICADO|Número de operación duplicado.'; END IF;
 SELECT id_estado_pago INTO STRICT v_estado_pago
 FROM public.cfg_estados_pago WHERE codigo='REGISTRADO' AND activo;
 SELECT id_estado_voucher INTO STRICT v_estado_voucher
 FROM public.cfg_estados_voucher WHERE codigo='PENDIENTE' AND activo;

 INSERT INTO public.pag_pagos(
  id_reserva,id_venta,id_plan_pago,id_estado_pago,id_metodo_pago,id_moneda,
  codigo,monto,fecha_operacion,numero_operacion,observaciones,id_usuario_registro
 ) VALUES(
   NULL,r.id_venta,r.id_plan_pago,v_estado_pago,r.id_metodo_pago,v_moneda,
   'PAG-INI-'||replace(r.id_carga::text,'-',''),
   r.monto,(r.fecha_operacion+time '12:00') AT TIME ZONE 'America/Lima',
   r.numero_operacion,'Voucher pendiente para inicial adicional',r.id_actor
 ) RETURNING id_pago INTO v_pago;

 INSERT INTO public.pag_vouchers(
  id_pago,id_estado_voucher,codigo,numero_version,nombre_archivo_original,
  clave_archivo,tipo_mime,tamanio_bytes,fecha_carga,id_usuario_carga,activo
 ) VALUES(
   v_pago,v_estado_voucher,'VOU-INI-'||replace(r.id_carga::text,'-',''),
   1,r.nombre_archivo,r.clave_archivo,r.tipo_mime,r.tamanio_bytes,
   now(),r.id_actor,true
 ) RETURNING id_voucher INTO v_voucher;

 UPDATE public.pag_cargas_voucher_inicial_v1
  SET id_pago=v_pago,id_voucher=v_voucher WHERE id_carga=p_id_carga;
 RETURN jsonb_build_object('idPago',v_pago,'idVoucher',v_voucher,
   'destino','INICIAL','estadoPago','REGISTRADO','estadoVoucher','PENDIENTE',
   'saldoAplicado',0,'reutilizado',false);
END;
$function$;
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
-- Las rutas antiguas no deben permitir observar/aprobar sin el flujo auditado.
-- Las funciones privadas SECURITY DEFINER de 187/183 conservan acceso como propietarias.
REVOKE ALL ON FUNCTION public.sp_fin_revisar_comprobante_venta_v1(bigint,bigint,bigint,boolean,varchar),
 public.sp_fin_revisar_desglose_venta_v1(bigint,bigint,boolean,varchar),
 public.sp_fin_conciliar_cobro_venta_v1(bigint,bigint,bigint,date,varchar,varchar),
 public.sp_fin_conciliar_desglose_venta_v1(bigint,bigint,bigint,date,varchar)
 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
COMMIT;
