-- 307: validaciones coherentes y consulta informativa de tasa vigente.
BEGIN;
ALTER TABLE sgi_asesores_privado.politicas_retencion_borrador DROP CONSTRAINT politicas_retencion_borrador_sustento_check, ADD CONSTRAINT politicas_retencion_borrador_sustento_check CHECK(length(btrim(sustento)) BETWEEN 10 AND 1000);
ALTER TABLE sgi_asesores_privado.politicas_retencion_aprobadas DROP CONSTRAINT politicas_retencion_aprobadas_sustento_check, ADD CONSTRAINT politicas_retencion_aprobadas_sustento_check CHECK(length(btrim(sustento)) BETWEEN 10 AND 1000);
CREATE OR REPLACE FUNCTION public.sp_crm_politica_retencion_borrador_crear_v1(p_actor bigint,p_desde date,p_tasa numeric,p_sustento text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE r sgi_asesores_privado.politicas_retencion_borrador%ROWTYPE;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false)
 THEN RAISE EXCEPTION 'DENEGADO|Solo Gerencia puede registrar propuestas.'; END IF;
 IF p_desde IS NULL OR p_desde<=(now() AT TIME ZONE 'America/Lima')::date OR p_tasa IS NULL OR p_tasa NOT BETWEEN 0 AND 100 OR p_tasa<>round(p_tasa,4) OR length(btrim(coalesce(p_sustento,''))) NOT BETWEEN 10 AND 1000
 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Indique tasa, fecha futura y sustento de 10 a 1000 caracteres.'; END IF;
 INSERT INTO sgi_asesores_privado.politicas_retencion_borrador(desde,tasa,sustento,actor) VALUES(p_desde,p_tasa,btrim(p_sustento),p_actor) RETURNING * INTO r;
 RETURN jsonb_build_object('id',r.id,'estado','BORRADOR','habilitada',false);
END $$;
CREATE OR REPLACE FUNCTION public.sp_crm_politica_retencion_aprobar_v1(p_actor bigint,p_politica bigint,p_sustento text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE p sgi_asesores_privado.politicas_retencion_borrador%ROWTYPE;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false) OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.approve'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|Solo Gerencia puede aprobar una política.'; END IF;
 SELECT * INTO p FROM sgi_asesores_privado.politicas_retencion_borrador WHERE id=p_politica;
 IF NOT FOUND OR p.desde<=(now() AT TIME ZONE 'America/Lima')::date OR length(btrim(coalesce(p_sustento,''))) NOT BETWEEN 10 AND 1000 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Seleccione un borrador con vigencia futura y sustento de aprobación.'; END IF;
 PERFORM pg_advisory_xact_lock(hashtextextended('politica-retencion-aprobacion',0));
 IF EXISTS(SELECT 1 FROM sgi_asesores_privado.politicas_retencion_aprobadas WHERE id_politica=p_politica OR desde=p.desde) THEN RAISE EXCEPTION 'VERSION_DESACTUALIZADA|Ya existe una aprobación para esta versión o vigencia.'; END IF;
 INSERT INTO sgi_asesores_privado.politicas_retencion_aprobadas(id_politica,desde,actor,sustento) VALUES(p.id,p.desde,p_actor,btrim(p_sustento));
 RETURN jsonb_build_object('id',p.id,'estado','APROBADA','desde',p.desde,'tasa',p.tasa);
END $$;
CREATE OR REPLACE FUNCTION public.sp_asesores_fin_cuenta_v1(p_actor bigint,p_cuenta bigint,p_habilitar boolean,p_motivo text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'pg_catalog','public','pg_temp' AS $$
DECLARE c public.fin_cuentas_financieras%ROWTYPE;
BEGIN
 PERFORM sgi_asesores_privado.exigir(p_actor,'finance.edit');
 PERFORM sgi_asesores_privado.exigir(p_actor,'advisors.commercial_configure');
 SELECT * INTO c FROM public.fin_cuentas_financieras WHERE id_cuenta_financiera=p_cuenta FOR UPDATE;
 IF NOT FOUND OR c.codigo ILIKE 'DEMO-%' OR NOT c.activo OR (c.fecha_cierre IS NOT NULL AND c.fecha_cierre<(now() AT TIME ZONE 'America/Lima')::date) OR p_habilitar IS NULL OR p_motivo IS NULL OR length(trim(p_motivo)) NOT BETWEEN 10 AND 500 THEN RAISE EXCEPTION 'ASESOR_INVALIDO|Cuenta o sustento inválido.'; END IF;
 IF c.permite_egresos=p_habilitar THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Sin cambio de autorización.'; END IF;
 IF NOT p_habilitar AND EXISTS(SELECT 1 FROM sgi_asesores_privado.fin_operaciones WHERE id_cuenta=p_cuenta AND tipo='LIQUIDACION' AND estado='PENDIENTE') THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Existen desembolsos pendientes.'; END IF;
 UPDATE public.fin_cuentas_financieras SET permite_egresos=p_habilitar,fecha_actualizacion=now() WHERE id_cuenta_financiera=p_cuenta;
 INSERT INTO sgi_asesores_privado.fin_cuentas_eventos(id_cuenta,anterior,nuevo,actor,motivo) VALUES(p_cuenta,c.permite_egresos,p_habilitar,p_actor,trim(p_motivo));
 RETURN jsonb_build_object('idCuenta',p_cuenta,'permiteEgresos',p_habilitar);
END $$;
CREATE FUNCTION public.sp_crm_retencion_vigente_v1(p_actor bigint) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'pg_catalog','pg_temp' AS $$
DECLARE r record;
BEGIN
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'annulments.view'::varchar),false) THEN RAISE EXCEPTION 'DENEGADO|No puede consultar la tasa.'; END IF;
 SELECT b.tasa,a.desde INTO r FROM sgi_asesores_privado.politicas_retencion_aprobadas a JOIN sgi_asesores_privado.politicas_retencion_borrador b ON b.id=a.id_politica WHERE a.desde<=(now() AT TIME ZONE 'America/Lima')::date ORDER BY a.desde DESC LIMIT 1;
 RETURN jsonb_build_object('tasa',r.tasa,'desde',r.desde);
END $$;
REVOKE ALL ON FUNCTION public.sp_crm_retencion_vigente_v1(bigint) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION public.sp_crm_retencion_vigente_v1(bigint) TO sigi_app_user,sgi_backend_user;
COMMIT;
