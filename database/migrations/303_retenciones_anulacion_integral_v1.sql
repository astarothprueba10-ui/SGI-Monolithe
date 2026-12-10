-- 303: política aprobada por Gerencia, desglose vinculante por expediente y conservación de comisión.
-- No introduce una tasa predeterminada, no cambia liquidaciones ni recuperaciones anteriores.
BEGIN;
ALTER TABLE public.seg_mfa_comercial DROP CONSTRAINT seg_mfa_comercial_accion_check;
ALTER TABLE public.seg_mfa_comercial ADD CONSTRAINT seg_mfa_comercial_accion_check CHECK(accion IN ('MATRIZ','TARIFA','DISPONIBILIDAD','IMPORTACION','PUBLICACION','ETAPAS','ASIGNACION','MANZANA','ASESOR_POLITICA','ASESOR_LABORAL','ASESOR_ALTA','ASESOR_TASAS','ASESOR_APROBAR','ASESOR_REGULARIZAR','ASESOR_ACTIVAR','ASESOR_RECUPERAR','ASESOR_JORNADA','ASESOR_ASISTENCIA','ASESOR_JUSTIFICAR','ASESOR_BONO','ASESOR_BONO_ANULAR','ASESOR_LIQ_REVISAR','ASESOR_LIQ_APROBAR','ASESOR_LIQ_ANULAR','ASESOR_FIN_REGISTRAR','ASESOR_FIN_CONFIRMAR','ASESOR_FIN_RECHAZAR','ASESOR_FIN_CUENTA','ASESOR_SEDE','ASESOR_RETENCION'));
CREATE TABLE sgi_asesores_privado.politicas_retencion_aprobadas (
 id_politica bigint PRIMARY KEY REFERENCES sgi_asesores_privado.politicas_retencion_borrador(id),
 desde date NOT NULL UNIQUE,
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 sustento text NOT NULL CHECK(length(btrim(sustento)) BETWEEN 40 AND 1000),
 aprobado_en timestamptz NOT NULL DEFAULT now(),
 CHECK(desde>(aprobado_en AT TIME ZONE 'America/Lima')::date)
);
CREATE TABLE sgi_asesores_privado.anulaciones_retenciones_desglose (
 id_solicitud bigint NOT NULL REFERENCES public.crm_solicitudes_anulacion(id_solicitud),
 version_propuesta integer NOT NULL CHECK(version_propuesta>0),
 id_politica bigint NOT NULL REFERENCES sgi_asesores_privado.politicas_retencion_aprobadas(id_politica),
 id_contrato bigint NOT NULL REFERENCES public.ven_contratos(id_contrato),
 huella_cobros text NOT NULL,
 calculo jsonb NOT NULL,
 actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 creado_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_solicitud,version_propuesta)
);
ALTER TABLE sgi_asesores_privado.politicas_retencion_aprobadas ENABLE ROW LEVEL SECURITY;
ALTER TABLE sgi_asesores_privado.anulaciones_retenciones_desglose ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.politicas_retencion_aprobadas,sgi_asesores_privado.anulaciones_retenciones_desglose FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;

CREATE FUNCTION public.sp_crm_politica_retencion_aprobar_v1(p_actor bigint,p_politica bigint,p_sustento text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE p sgi_asesores_privado.politicas_retencion_borrador%ROWTYPE;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Solo Gerencia puede aprobar una política.'; END IF;
 SELECT * INTO p FROM sgi_asesores_privado.politicas_retencion_borrador WHERE id=p_politica;
 IF NOT FOUND OR p.desde<=(now() AT TIME ZONE 'America/Lima')::date OR length(btrim(coalesce(p_sustento,''))) NOT BETWEEN 40 AND 1000 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Seleccione un borrador con vigencia futura y sustento de aprobación.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('politica-retencion-aprobacion',0));
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas_retencion_aprobadas WHERE id_politica=p_politica OR desde=p.desde) THEN RAISE EXCEPTION 'VERSION_DESACTUALIZADA|Ya existe una aprobación para esta versión o vigencia.'; END IF;
 INSERT INTO sgi_asesores_privado.politicas_retencion_aprobadas(id_politica,desde,actor,sustento) VALUES(p.id,p.desde,p_actor,btrim(p_sustento));
 RETURN jsonb_build_object('id',p.id,'estado','APROBADA','desde',p.desde,'tasa',p.tasa);
END $$;
CREATE OR REPLACE FUNCTION public.sp_crm_politicas_retencion_borrador_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false) OR NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar),false)) THEN RAISE EXCEPTION 'DENEGADO|No tiene permiso para consultar propuestas de retención.'; END IF;
 RETURN jsonb_build_object('habilitada',EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas_retencion_aprobadas WHERE desde<=(now() AT TIME ZONE 'America/Lima')::date),'versiones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'desde',p.desde,'tasa',p.tasa,'sustento',p.sustento,'actor',p.actor,'creadoEn',p.creado_en,'estado',CASE WHEN a.id_politica IS NULL THEN 'BORRADOR' ELSE 'APROBADA' END,'aprobador',a.actor,'aprobadoEn',a.aprobado_en,'sustentoAprobacion',a.sustento) ORDER BY p.id DESC) FROM sgi_asesores_privado.politicas_retencion_borrador p LEFT JOIN sgi_asesores_privado.politicas_retencion_aprobadas a ON a.id_politica=p.id),'[]'::jsonb));
END $$;

-- Política aplicable exclusivamente a contratos nuevos, firmados a partir de su vigencia.
-- Ninguna tasa vigente hoy se presume aplicable a un contrato anterior.
CREATE FUNCTION sgi_asesores_privado.politica_retencion_contrato_v1(p_venta bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE c record; p record;
BEGIN
 IF (SELECT count(*) FROM public.ven_contratos WHERE id_venta=p_venta)<>1 THEN RETURN NULL; END IF;
 SELECT id_contrato,fecha_firma INTO c FROM public.ven_contratos WHERE id_venta=p_venta;
 IF c.fecha_firma IS NULL OR c.fecha_firma>(now() AT TIME ZONE 'America/Lima')::date THEN RETURN NULL; END IF;
 SELECT a.id_politica,a.desde,b.tasa INTO p FROM sgi_asesores_privado.politicas_retencion_aprobadas a JOIN sgi_asesores_privado.politicas_retencion_borrador b ON b.id=a.id_politica WHERE a.desde<=c.fecha_firma ORDER BY a.desde DESC LIMIT 1;
 IF NOT FOUND THEN RETURN NULL; END IF;
 RETURN jsonb_build_object('idPolitica',p.id_politica,'desde',p.desde,'tasa',p.tasa,'idContrato',c.id_contrato,'fechaFirma',c.fecha_firma);
END $$;

CREATE FUNCTION public.sp_crm_retencion_expediente_v2(p_actor bigint,p_solicitud bigint,p_version integer,p_simulacion bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE s public.crm_solicitudes_anulacion%ROWTYPE; p jsonb; r jsonb; d jsonb; vigente boolean;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false) OR NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_legal'::varchar),false)) THEN RAISE EXCEPTION 'DENEGADO|No tiene permiso para consultar la liquidación.'; END IF;
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud;
 IF NOT FOUND OR NOT coalesce(public.fn_crm_puede_consultar_operacion_anulacion_v1(p_actor,s.tipo_operacion::varchar,coalesce(s.id_venta,s.id_reserva)),false) THEN RAISE EXCEPTION 'DENEGADO|Expediente fuera de alcance.'; END IF;
 IF s.version IS DISTINCT FROM p_version THEN RAISE EXCEPTION 'VERSION_DESACTUALIZADA|Actualice el expediente.'; END IF;
 SELECT x.calculo||jsonb_build_object('versionPropuesta',x.version_propuesta,'idContrato',x.id_contrato,'idPolitica',x.id_politica),l.huella=x.huella_cobros INTO d,vigente
 FROM sgi_asesores_privado.anulaciones_retenciones_desglose x JOIN public.crm_anulaciones_liquidaciones l ON l.id_solicitud=x.id_solicitud AND l.version_expediente=x.version_propuesta WHERE x.id_solicitud=p_solicitud;
 IF s.tipo_operacion<>'VENTA' OR s.categoria_motivo<>'DESISTIMIENTO_CLIENTE' THEN RETURN jsonb_build_object('estado','NO_APLICA','habilitada',false); END IF;
 IF s.estado IN ('EJECUTADA','RECHAZADA','CANCELADA') OR NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar),false)) THEN RETURN jsonb_build_object('estado','HISTORIAL','habilitada',false,'desgloseGuardado',d,'desgloseVigente',coalesce(vigente,false)); END IF;
 p:=sgi_asesores_privado.politica_retencion_contrato_v1(s.id_venta);
 r:=public.sp_crm_previsualizar_retencion_v1(p_actor,p_solicitud,p_version,coalesce(p_simulacion,(p->>'idPolitica')::bigint));
 RETURN r||jsonb_build_object('habilitada',p IS NOT NULL AND p_simulacion IS NULL,'politicaAplicable',p,'desgloseGuardado',d,'desgloseVigente',coalesce(vigente,false),'simulacion',p_simulacion IS NOT NULL);
END $$;

-- Reutiliza exactamente la evaluación financiera existente. Los montos no vienen del navegador.
CREATE FUNCTION public.sp_crm_enviar_retencion_desglosada_v1(p_actor bigint,p_solicitud bigint,p_version integer,p_aplica boolean,p_sustento text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE s public.crm_solicitudes_anulacion%ROWTYPE; p jsonb; r jsonb; resultado jsonb; li public.crm_anulaciones_liquidaciones%ROWTYPE; huella text;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.reject'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Se requiere Finanzas independiente.'; END IF;
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud;
 IF NOT FOUND OR s.tipo_operacion<>'VENTA' OR s.categoria_motivo<>'DESISTIMIENTO_CLIENTE' OR s.estado<>'PENDIENTE_FINANZAS' THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Expediente no aplicable.'; END IF;
 PERFORM 1 FROM public.ven_ventas WHERE id_venta=s.id_venta FOR UPDATE;
 PERFORM 1 FROM public.ven_contratos WHERE id_venta=s.id_venta ORDER BY id_contrato FOR UPDATE;
 SELECT * INTO s FROM public.crm_solicitudes_anulacion WHERE id_solicitud=p_solicitud FOR UPDATE;
 IF s.version IS DISTINCT FROM p_version OR s.estado<>'PENDIENTE_FINANZAS' OR s.tipo_operacion<>'VENTA' OR s.categoria_motivo<>'DESISTIMIENTO_CLIENTE' THEN RAISE EXCEPTION 'VERSION_DESACTUALIZADA|Actualice el expediente.'; END IF;
 p:=sgi_asesores_privado.politica_retencion_contrato_v1(s.id_venta);
 IF p IS NULL THEN RAISE EXCEPTION 'DATOS_INVALIDOS|No existe política aprobada aplicable al contrato.'; END IF;
 r:=public.sp_crm_previsualizar_retencion_v1(p_actor,p_solicitud,p_version,(p->>'idPolitica')::bigint);
 IF r->>'estado' IS DISTINCT FROM 'CALCULADA' THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Concilie todos los cobros y comisiones antes de enviar.'; END IF;
 IF p_aplica IS NULL OR length(btrim(coalesce(p_sustento,''))) NOT BETWEEN 40 AND 2000 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Indique si procede la retención y sustente la cláusula contractual.'; END IF;
 IF NOT p_aplica THEN
  r:=r||sgi_asesores_privado.calcular_retencion_desistimiento_v1((r->>'abonado')::numeric,(r->>'comisionPagada')::numeric,(p->>'tasa')::numeric,false)||jsonb_build_object('administrativosCalculados',0,'comisionNoCubierta',0,'administrativosNoCubiertos',0);
 END IF;
 r:=r||jsonb_build_object('aplicaRetencion',p_aplica);
 huella:=public.fn_crm_resumen_financiero_anulacion_v1(s.tipo_operacion::varchar,s.id_venta)->>'huella';
 IF huella IS NULL THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|No se pudo verificar la huella de cobros.'; END IF;
 INSERT INTO sgi_asesores_privado.anulaciones_retenciones_desglose(id_solicitud,version_propuesta,id_politica,id_contrato,huella_cobros,calculo,actor)
 VALUES(p_solicitud,p_version+1,(p->>'idPolitica')::bigint,(p->>'idContrato')::bigint,huella,r-'versionExpediente'-'habilitada'-'nota',p_actor);
 resultado:=public.sp_crm_enviar_evaluacion_financiera_anulacion_v1(p_actor,p_solicitud,p_version,'CONFORME'::varchar,(r->>'devolucionPropuesta')::numeric,(r->>'retencionTotal')::numeric,p_sustento);
 SELECT * INTO li FROM public.crm_anulaciones_liquidaciones WHERE id_solicitud=p_solicitud;
 IF li.id_solicitud IS NULL OR li.devolucion IS DISTINCT FROM (r->>'devolucionPropuesta')::numeric OR li.retencion IS DISTINCT FROM (r->>'retencionTotal')::numeric OR li.recibido IS DISTINCT FROM (r->>'abonado')::numeric OR li.moneda IS DISTINCT FROM r->>'moneda' OR li.id_revisor IS DISTINCT FROM p_actor THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|La propuesta no coincide con el cálculo.'; END IF;
 IF li.version_expediente IS DISTINCT FROM p_version+1 OR li.huella IS DISTINCT FROM huella THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|Cambió la fuente de la propuesta.'; END IF;
 RETURN resultado;
END $$;

-- Impide que la evaluación manual conforme sustituya la propuesta estructurada.
CREATE FUNCTION sgi_asesores_privado.guard_dictamen_retencion_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE p jsonb; li public.crm_anulaciones_liquidaciones%ROWTYPE; d sgi_asesores_privado.anulaciones_retenciones_desglose%ROWTYPE;
BEGIN
 IF OLD.estado<>'PENDIENTE_FINANZAS' OR NEW.estado NOT IN ('PENDIENTE_LEGAL','EN_REVISION') OR NEW.tipo_operacion<>'VENTA' OR NEW.categoria_motivo<>'DESISTIMIENTO_CLIENTE' THEN RETURN NEW; END IF;
 IF NOT EXISTS(SELECT 1 FROM public.crm_anulaciones_revisiones r WHERE r.id_solicitud=NEW.id_solicitud AND r.tipo_revision='FINANCIERA' AND r.resultado='CONFORME' AND r.version_solicitud=OLD.version) THEN RETURN NEW; END IF;
 p:=sgi_asesores_privado.politica_retencion_contrato_v1(NEW.id_venta);
 IF p IS NULL THEN RETURN NEW; END IF;
 SELECT * INTO li FROM public.crm_anulaciones_liquidaciones WHERE id_solicitud=NEW.id_solicitud;
 SELECT * INTO d FROM sgi_asesores_privado.anulaciones_retenciones_desglose WHERE id_solicitud=NEW.id_solicitud AND version_propuesta=li.version_expediente;
 IF d.id_solicitud IS NULL OR d.id_politica IS DISTINCT FROM (p->>'idPolitica')::bigint OR d.huella_cobros IS DISTINCT FROM li.huella OR li.retencion IS DISTINCT FROM (d.calculo->>'retencionTotal')::numeric OR li.devolucion IS DISTINCT FROM (d.calculo->>'devolucionPropuesta')::numeric THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Use la propuesta desglosada de la política aprobada.'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_guard_dictamen_retencion BEFORE UPDATE OF estado ON public.crm_solicitudes_anulacion FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_dictamen_retencion_v1();
REVOKE ALL ON FUNCTION sgi_asesores_privado.guard_dictamen_retencion_v1() FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;

-- El cierre (incluidos accesos antiguos) no puede saltarse el desglose cuando existe una política aplicable.
-- Se ejecuta en la transacción del cierre: un error revierte cualquier egreso anterior de esa misma operación.
CREATE FUNCTION sgi_asesores_privado.guard_cierre_retencion_v1() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE p jsonb; r jsonb; d sgi_asesores_privado.anulaciones_retenciones_desglose%ROWTYPE; li public.crm_anulaciones_liquidaciones%ROWTYPE; legal public.crm_anulaciones_revisiones%ROWTYPE;
BEGIN
 IF NEW.estado<>'EJECUTADA' THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' AND OLD.estado='EJECUTADA' THEN RETURN NEW; END IF;
 IF NEW.tipo_operacion<>'VENTA' OR NEW.categoria_motivo<>'DESISTIMIENTO_CLIENTE' OR NEW.id_venta IS NULL THEN
   IF EXISTS(SELECT 1 FROM sgi_asesores_privado.anulaciones_retenciones_desglose x JOIN public.crm_anulaciones_liquidaciones l ON l.id_solicitud=x.id_solicitud AND l.version_expediente=x.version_propuesta WHERE x.id_solicitud=NEW.id_solicitud AND x.huella_cobros=l.huella) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|Cambió la causal del expediente desglosado.'; END IF;
   RETURN NEW;
 END IF;
 p:=sgi_asesores_privado.politica_retencion_contrato_v1(NEW.id_venta);
 IF p IS NULL THEN
   IF EXISTS(SELECT 1 FROM sgi_asesores_privado.anulaciones_retenciones_desglose x JOIN public.crm_anulaciones_liquidaciones l ON l.id_solicitud=x.id_solicitud AND l.version_expediente=x.version_propuesta WHERE x.id_solicitud=NEW.id_solicitud AND x.huella_cobros=l.huella) THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|Cambió el contrato de la propuesta desglosada.'; END IF;
   RETURN NEW;
 END IF;
 IF TG_OP='INSERT' THEN RAISE EXCEPTION 'REVISION_OBLIGATORIA|Debe tramitar expediente y propuesta desglosada.'; END IF;
 SELECT * INTO li FROM public.crm_anulaciones_liquidaciones WHERE id_solicitud=NEW.id_solicitud FOR UPDATE;
 SELECT * INTO d FROM sgi_asesores_privado.anulaciones_retenciones_desglose WHERE id_solicitud=NEW.id_solicitud AND version_propuesta=li.version_expediente;
 IF d.id_solicitud IS NULL OR d.id_politica IS DISTINCT FROM (p->>'idPolitica')::bigint OR d.id_contrato IS DISTINCT FROM (p->>'idContrato')::bigint OR d.huella_cobros IS DISTINCT FROM li.huella THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|Se requiere propuesta desglosada vigente; devuelva a Finanzas.'; END IF;
 r:=public.sp_crm_previsualizar_retencion_v1(NEW.id_usuario_ejecucion,NEW.id_solicitud,OLD.version,d.id_politica);
 IF r->>'estado' IS DISTINCT FROM 'CALCULADA' OR (d.calculo->>'aplicaRetencion') IS NULL THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|No se pudo revalidar la fuente del cálculo.'; END IF;
 IF NOT (d.calculo->>'aplicaRetencion')::boolean THEN
  r:=r||sgi_asesores_privado.calcular_retencion_desistimiento_v1((r->>'abonado')::numeric,(r->>'comisionPagada')::numeric,(p->>'tasa')::numeric,false)||jsonb_build_object('administrativosCalculados',0,'comisionNoCubierta',0,'administrativosNoCubiertos',0);
 END IF;
 r:=r||jsonb_build_object('aplicaRetencion',(d.calculo->>'aplicaRetencion')::boolean);
 IF (r-'versionExpediente'-'habilitada'-'nota') IS DISTINCT FROM d.calculo OR li.devolucion IS DISTINCT FROM (r->>'devolucionPropuesta')::numeric OR li.retencion IS DISTINCT FROM (r->>'retencionTotal')::numeric OR li.recibido IS DISTINCT FROM (r->>'abonado')::numeric OR li.moneda IS DISTINCT FROM r->>'moneda' THEN RAISE EXCEPTION 'REVISION_DESACTUALIZADA|Cambió el cálculo de retenciones; devuelva a Finanzas.'; END IF;
 SELECT * INTO legal FROM public.crm_anulaciones_revisiones WHERE id_solicitud=NEW.id_solicitud AND tipo_revision='LEGAL' ORDER BY fecha_revision DESC,id_revision DESC LIMIT 1;
 IF legal.resultado IS DISTINCT FROM 'CONFORME' OR legal.referencia_evidencia IS NULL OR legal.version_solicitud IS NULL OR legal.version_solicitud<li.version_expediente OR legal.fecha_revision IS NULL OR legal.fecha_revision<li.fecha OR legal.id_usuario_revisor IS NULL OR legal.id_usuario_revisor IN (li.id_revisor,NEW.id_usuario_ejecucion) THEN RAISE EXCEPTION 'REVISION_LEGAL_OBLIGATORIA|Legal debe revisar la propuesta desglosada y su procedencia contractual.'; END IF;
 RETURN NEW;
END $$;
CREATE TRIGGER trg_guard_cierre_retencion BEFORE INSERT OR UPDATE OF estado ON public.crm_solicitudes_anulacion FOR EACH ROW EXECUTE FUNCTION sgi_asesores_privado.guard_cierre_retencion_v1();

ALTER TABLE sgi_asesores_privado.anulaciones_eventos DROP CONSTRAINT anulaciones_eventos_evento_check;
ALTER TABLE sgi_asesores_privado.anulaciones_eventos ADD CONSTRAINT anulaciones_eventos_evento_check CHECK(evento IN ('BLOQUEO','RECHAZADA','CANCELADA','ANULACION_ECONOMICA','REVISION_DESEMBOLSO','RECUPERACION_POR_EVALUAR','COMISION_CONSERVADA'));
CREATE OR REPLACE FUNCTION sgi_asesores_privado.evento_anulacion_comisiones() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE c record; evento text; actor bigint; pago jsonb; confirmado numeric; caso text; anterior text;
BEGIN
 IF NEW.tipo_operacion<>'VENTA' OR NEW.id_venta IS NULL THEN RETURN NEW; END IF;
 IF TG_OP='UPDATE' AND OLD.estado=NEW.estado THEN RETURN NEW; END IF;
 IF TG_OP='INSERT' THEN
   -- La solicitud normal ya bloquea la venta; también protege las altas por otros canales.
   PERFORM 1 FROM public.ven_ventas WHERE id_venta=NEW.id_venta FOR UPDATE;
 END IF;
 IF NEW.estado IN ('RECHAZADA','CANCELADA') THEN
   evento:=NEW.estado; actor:=NEW.id_usuario_decision;
 ELSIF NEW.estado='EJECUTADA' THEN
   IF NOT EXISTS(SELECT 1 FROM public.ven_ventas v JOIN public.cfg_estados_venta e USING(id_estado_venta) WHERE v.id_venta=NEW.id_venta AND e.codigo='ANULADA') THEN
     RAISE EXCEPTION 'ASESOR_CONFLICTO|La venta aún no está anulada.';
   END IF;
   actor:=NEW.id_usuario_ejecucion;
 ELSE
   IF TG_OP='UPDATE' AND OLD.estado NOT IN ('RECHAZADA','CANCELADA') THEN RETURN NEW; END IF;
   evento:='BLOQUEO'; actor:=NEW.id_usuario_solicitante;
 END IF;
 FOR c IN SELECT co.*,ec.codigo estado_comision FROM public.com_comisiones co
 JOIN public.com_ventas_asesores va USING(id_venta_asesor) JOIN public.cfg_estados_comision ec USING(id_estado_comision)
 WHERE va.id_venta=NEW.id_venta ORDER BY co.id_comision
 LOOP
   anterior:=c.estado_comision;
   IF NEW.estado='EJECUTADA' THEN
     PERFORM 1 FROM public.com_comisiones WHERE id_comision=c.id_comision FOR UPDATE;
     IF anterior='ANULADA' THEN CONTINUE; END IF;
     pago:=sgi_asesores_privado.desembolso_comision(c.id_comision);
     confirmado:=(pago->>'confirmado')::numeric;
     IF anterior IN ('PENDIENTE','APROBADA') AND c.fecha_pago IS NULL AND confirmado=0 AND (pago->>'pendientes')::int=0 AND (pago->>'inconsistentes')::int=0 THEN
       IF actor IS NULL THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|La ejecución de venta requiere responsable.'; END IF;
       UPDATE public.com_comisiones SET id_estado_comision=(SELECT id_estado_comision FROM public.cfg_estados_comision WHERE codigo='ANULADA' AND activo),
       fecha_anulacion=now(),id_usuario_anulacion=actor,motivo_anulacion=left('Anulación ejecutada #'||NEW.id_solicitud||' · '||NEW.motivo,255),fecha_actualizacion=now()
       WHERE id_comision=c.id_comision;
       evento:='ANULACION_ECONOMICA';
     ELSE
       IF anterior='PAGADA' AND c.fecha_pago IS NOT NULL AND confirmado=c.monto_comision_final AND confirmado>0 AND (pago->>'pendientes')::int=0 AND (pago->>'inconsistentes')::int=0 THEN
         -- Una comisión legítimamente desembolsada conserva su estado, importe y egreso.
         evento:='COMISION_CONSERVADA';
       ELSE
         -- Solo conciliación de datos anómalos; no autoriza ni genera un cobro al asesor.
         INSERT INTO sgi_asesores_privado.recuperaciones(id_comision,id_solicitud,id_moneda,monto_comision,estado,monto_pagado)
         VALUES(c.id_comision,NEW.id_solicitud,c.id_moneda,c.monto_comision_final,'REQUIERE_CONCILIACION',confirmado) ON CONFLICT(id_comision) DO NOTHING;
         evento:='REVISION_DESEMBOLSO';
       END IF;
     END IF;
   ELSIF anterior='ANULADA' THEN CONTINUE;
   END IF;
   INSERT INTO sgi_asesores_privado.anulaciones_eventos(id_comision,id_solicitud,evento,estado_previo,actor)
   VALUES(c.id_comision,NEW.id_solicitud,evento,anterior,actor) ON CONFLICT DO NOTHING;
 END LOOP;
 RETURN NEW;
END $$;

REVOKE ALL ON FUNCTION sgi_asesores_privado.politica_retencion_contrato_v1(bigint),sgi_asesores_privado.guard_cierre_retencion_v1() FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
REVOKE ALL ON FUNCTION public.sp_crm_politica_retencion_aprobar_v1(bigint,bigint,text),public.sp_crm_retencion_expediente_v2(bigint,bigint,integer,bigint),public.sp_crm_enviar_retencion_desglosada_v1(bigint,bigint,integer,boolean,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_politica_retencion_aprobar_v1(bigint,bigint,text),public.sp_crm_retencion_expediente_v2(bigint,bigint,integer,bigint),public.sp_crm_enviar_retencion_desglosada_v1(bigint,bigint,integer,boolean,text) TO sigi_app_user,sgi_backend_user;
COMMIT;
