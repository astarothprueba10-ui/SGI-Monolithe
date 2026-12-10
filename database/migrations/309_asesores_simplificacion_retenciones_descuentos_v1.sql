-- 309: configuración de retenciones en un solo MFA, nombres de responsables y descuentos pendientes.
-- Cierre operativo de regularizaciones históricas sin eliminar sus registros.
BEGIN;
ALTER TABLE public.seg_mfa_comercial DROP CONSTRAINT seg_mfa_comercial_accion_check,
 ADD CONSTRAINT seg_mfa_comercial_accion_check CHECK(accion IN ('MATRIZ','TARIFA','DISPONIBILIDAD','IMPORTACION','PUBLICACION','ETAPAS','ASIGNACION','MANZANA','ASESOR_POLITICA','ASESOR_LABORAL','ASESOR_ALTA','ASESOR_TASAS','ASESOR_APROBAR','ASESOR_REGULARIZAR','ASESOR_ACTIVAR','ASESOR_RECUPERAR','ASESOR_JORNADA','ASESOR_ASISTENCIA','ASESOR_JUSTIFICAR','ASESOR_BONO','ASESOR_BONO_ANULAR','ASESOR_LIQ_REVISAR','ASESOR_LIQ_APROBAR','ASESOR_LIQ_ANULAR','ASESOR_FIN_REGISTRAR','ASESOR_FIN_CONFIRMAR','ASESOR_FIN_RECHAZAR','ASESOR_FIN_CUENTA','ASESOR_SEDE','ASESOR_RETENCION','ASESOR_INCIDENCIA_POLITICA','ASESOR_INCIDENCIA_DECIDIR','ASESOR_RETENCION_CONFIGURAR'));

CREATE FUNCTION public.sp_crm_politica_retencion_configurar_v1(p_actor bigint,p_desde date,p_tasa numeric,p_sustento text) RETURNS jsonb
LANGUAGE plpgsql SECURITY INVOKER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE r jsonb;
BEGIN
 -- Core valida Gerencia y consume el MFA ligado a fecha, tasa y sustento.
 -- Las dos escrituras existentes forman una única transacción; no queda borrador si falla la aprobación.
 r:=public.sp_crm_politica_retencion_borrador_crear_v1(p_actor,p_desde,p_tasa,p_sustento);
 RETURN public.sp_crm_politica_retencion_aprobar_v1(p_actor,(r->>'id')::bigint,p_sustento);
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_politica_retencion_configurar_v1(bigint,date,numeric,text) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_politica_retencion_configurar_v1(bigint,date,numeric,text) TO sigi_app_user,sgi_backend_user;

CREATE OR REPLACE FUNCTION public.sp_crm_politicas_retencion_borrador_listar_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false) OR NOT (coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) OR coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.review_finance'::varchar),false)) THEN RAISE EXCEPTION 'DENEGADO|No tiene permiso para consultar propuestas de retención.'; END IF;
 RETURN jsonb_build_object('habilitada',EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas_retencion_aprobadas WHERE desde<=(now() AT TIME ZONE 'America/Lima')::date),
 'versiones',coalesce((SELECT jsonb_agg(jsonb_build_object('id',p.id,'desde',p.desde,'tasa',p.tasa,'sustento',p.sustento,'actor',p.actor,
 'actorNombre',nullif(btrim(concat_ws(' ',pr.nombres,pr.apellido_paterno,pr.apellido_materno)),''),'creadoEn',p.creado_en,
 'estado',CASE WHEN a.id_politica IS NULL THEN 'BORRADOR' ELSE 'APROBADA' END,'aprobador',a.actor,
 'aprobadorNombre',nullif(btrim(concat_ws(' ',pa.nombres,pa.apellido_paterno,pa.apellido_materno)),''),'aprobadoEn',a.aprobado_en,'sustentoAprobacion',a.sustento) ORDER BY p.id DESC)
 FROM sgi_asesores_privado.politicas_retencion_borrador p
 LEFT JOIN sgi_asesores_privado.politicas_retencion_aprobadas a ON a.id_politica=p.id
 LEFT JOIN public.seg_usuarios ur ON ur.id_usuario=p.actor LEFT JOIN public.core_personas pr ON pr.id_persona=ur.id_persona
 LEFT JOIN public.seg_usuarios ua ON ua.id_usuario=a.actor LEFT JOIN public.core_personas pa ON pa.id_persona=ua.id_persona),'[]'::jsonb));
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_politicas_retencion_borrador_listar_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_politicas_retencion_borrador_listar_v1(bigint) TO sigi_app_user,sgi_backend_user;

CREATE OR REPLACE FUNCTION public.sp_asesores_resumen_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE descuentos jsonb:=NULL;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.view');
 IF coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'advisors.labor_configure'::varchar),false) THEN
  SELECT coalesce(jsonb_agg(to_jsonb(d) ORDER BY d.moneda),'[]'::jsonb) INTO descuentos FROM (
   SELECT btrim(m.codigo) moneda,sum(a.descuento_propuesto) monto
   FROM sgi_asesores_privado.asistencias a JOIN public.cfg_monedas m USING(id_moneda)
   WHERE a.estado='INJUSTIFICADA' AND a.descuento_propuesto>0
     AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.liquidacion_conceptos x JOIN sgi_asesores_privado.liquidaciones l USING(id_liquidacion)
       WHERE x.tipo='DESCUENTO' AND x.origen=a.id_asistencia AND x.activo AND l.estado IN ('PAGADA','LIQUIDADA_SIN_PAGO'))
   GROUP BY btrim(m.codigo)
  )d;
 END IF;
 RETURN jsonb_build_object('asesores',coalesce((SELECT jsonb_agg(to_jsonb(a) ORDER BY a.id_asesor) FROM public.sp_listar_asesores() a),'[]'::jsonb),
 'comisiones',public.sp_asesores_comisiones_listar_v3(p_actor),'descuentosPendientes',descuentos);
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_resumen_v1(bigint) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_resumen_v1(bigint) TO service_role,sigi_app_user,sgi_backend_user;

CREATE OR REPLACE FUNCTION public.sp_asesores_revision_motor_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE control sgi_asesores_privado.motor%ROWTYPE;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 SELECT * INTO control FROM sgi_asesores_privado.motor WHERE unico;
 RETURN jsonb_build_object('motor',to_jsonb(control));
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_motor_configurar_v1(p_actor bigint,p_habilitar boolean,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE control sgi_asesores_privado.motor%ROWTYPE; hoy date:=(now() AT TIME ZONE 'America/Lima')::date;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 IF p_habilitar IS DISTINCT FROM true THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|El motor debe permanecer activo.'; END IF;
 IF p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Sustento requerido.'; END IF;
 SELECT * INTO control FROM sgi_asesores_privado.motor WHERE unico FOR UPDATE;
 IF NOT FOUND THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Falta configuración inicial del motor.'; END IF;
 IF control.habilitado THEN RETURN to_jsonb(control); END IF;
 IF NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas WHERE desde<=hoy)
   OR EXISTS(SELECT 1 FROM public.sp_listar_asesores() a JOIN public.com_asesores ca USING(id_asesor) JOIN public.cfg_tipos_asesor t USING(id_tipo_asesor)
       WHERE t.codigo='INTERNO' AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales l WHERE l.id_asesor=a.id_asesor AND l.desde<=hoy))
 THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Configure política vigente y condiciones de todos los asesores internos operativos.'; END IF;
 UPDATE sgi_asesores_privado.motor SET habilitado=true,corte=clock_timestamp(),actualizado_por=p_actor,actualizado_en=now(),motivo=trim(p_motivo) WHERE unico RETURNING * INTO control;
 INSERT INTO sgi_asesores_privado.motor_eventos(habilitado,corte,actor,motivo) VALUES(control.habilitado,control.corte,p_actor,control.motivo);
 RETURN to_jsonb(control);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_regularizar_v1(p_actor bigint,p_venta bigint,p_motivo text,p_sin_pago_previo boolean,p_huella text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 RAISE EXCEPTION 'ASESOR_CONFLICTO|La regularización histórica está cerrada.';
END $$;
REVOKE ALL ON FUNCTION public.sp_asesores_revision_motor_v1(bigint),public.sp_asesores_motor_configurar_v1(bigint,boolean,text),public.sp_asesores_regularizar_v1(bigint,bigint,text,boolean,text) FROM PUBLIC,anon,authenticated;
GRANT EXECUTE ON FUNCTION public.sp_asesores_revision_motor_v1(bigint),public.sp_asesores_motor_configurar_v1(bigint,boolean,text),public.sp_asesores_regularizar_v1(bigint,bigint,text,boolean,text) TO service_role,sigi_app_user,sgi_backend_user;
COMMIT;
