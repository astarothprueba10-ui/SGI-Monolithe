-- 190: altas y bajas lógicas de cuentas receptoras con el TOTP financiero existente.
-- No modifica ni elimina cuentas existentes, pagos o movimientos.
BEGIN;
ALTER TABLE public.fin_cuentas_receptoras_auditoria_v1
 DROP CONSTRAINT fin_cuentas_receptoras_auditoria_v1_accion_check;
ALTER TABLE public.fin_cuentas_receptoras_auditoria_v1
 ADD CONSTRAINT fin_cuentas_receptoras_auditoria_v1_accion_check
 CHECK(accion IN ('CREACION_CUENTA','DESACTIVACION_CUENTA'));

CREATE TABLE sgi_finanzas_privado.cuenta_receptora_mfa_eventos_v1 (
 id_actor bigint NOT NULL REFERENCES public.seg_usuarios(id_usuario),
 paso_totp bigint NOT NULL,
 accion varchar(20) NOT NULL CHECK(accion IN ('ALTA','BAJA')),
 id_cuenta bigint NOT NULL REFERENCES public.fin_cuentas_financieras(id_cuenta_financiera),
 version_sesion bigint NOT NULL,
 registrado_en timestamptz NOT NULL DEFAULT now(),
 PRIMARY KEY(id_actor,paso_totp)
);
ALTER TABLE sgi_finanzas_privado.cuenta_receptora_mfa_eventos_v1 ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_finanzas_privado.cuenta_receptora_mfa_eventos_v1 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

CREATE FUNCTION sgi_finanzas_privado.sp_fin_gestionar_cuenta_mfa_v1(
 p_actor bigint,p_version bigint,p_paso bigint,p_accion varchar,p_cuenta bigint,
 p_tipo varchar,p_nombre varchar,p_entidad varchar,p_titular varchar,p_numero varchar,p_cci varchar,p_moneda varchar)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
DECLARE r jsonb; c record; cuenta bigint;
BEGIN
 IF NOT coalesce(public.fn_fin_gerencia_configura_cuentas_v1(p_actor),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'financing.configure'::varchar),false)
 OR NOT EXISTS(SELECT 1 FROM public.seg_usuarios u JOIN public.cfg_estados_usuario e USING(id_estado_usuario)
 WHERE u.id_usuario=p_actor AND u.version_sesiones=p_version AND e.codigo='ACTIVO' AND e.activo AND e.permite_acceso
 AND NOT u.requiere_cambio_password AND (u.bloqueado_hasta IS NULL OR u.bloqueado_hasta<=now()))
 THEN RAISE EXCEPTION 'ACCESO_DENEGADO|Gerencia autorizada y sesión vigente requeridas.'; END IF;
 -- Auth Service verifica criptográficamente el código y consume su paso en esta misma transacción.
 -- No se acepta una validación antigua, una bandera del navegador ni un recibo de políticas.
 IF p_paso IS NULL OR p_paso<0 OR NOT EXISTS(
 SELECT 1 FROM public.seg_fin_totp_cuentas t WHERE t.id_usuario=p_actor
 AND t.secreto_cifrado IS NOT NULL AND t.habilitado_en IS NOT NULL AND t.revocado_en IS NULL
 AND t.ultimo_paso_totp=p_paso AND t.intentos_fallidos=0 AND t.bloqueo_hasta IS NULL
 AND t.xmin::text::numeric=mod(pg_current_xact_id()::text::numeric,4294967296::numeric)
 ) OR EXISTS(SELECT 1 FROM sgi_finanzas_privado.cuenta_receptora_mfa_eventos_v1 e WHERE e.id_actor=p_actor AND e.paso_totp=p_paso)
 THEN RAISE EXCEPTION 'MFA_REQUERIDA|Se requiere un código nuevo validado en esta operación.'; END IF;
 IF p_accion='ALTA' AND p_cuenta IS NULL THEN
  IF p_tipo='BANCO' THEN
   r:=public.sp_fin_crear_cuenta_receptora_v1(p_actor,p_nombre,p_entidad,p_titular,p_numero,p_cci,p_moneda);
  ELSIF p_tipo IN ('CAJA','BILLETERA_DIGITAL') AND p_cci IS NULL THEN
   r:=sgi_finanzas_privado.sp_fin_crear_cuenta_no_bancaria_v1(p_actor,p_tipo,p_nombre,p_entidad,p_titular,p_numero,p_moneda);
  ELSE RAISE EXCEPTION 'DATOS_INVALIDOS|Tipo de cuenta inválido.'; END IF;
  cuenta:=(r->>'idCuenta')::bigint;
 ELSIF p_accion='BAJA' AND p_cuenta>0 THEN
  SELECT cf.id_cuenta_financiera,cf.codigo,cf.nombre,cf.numero_cuenta,cf.activo,cf.permite_ingresos,
   cf.fecha_cierre,t.codigo tipo,m.codigo moneda INTO c
  FROM public.fin_cuentas_financieras cf JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
  JOIN public.cfg_monedas m USING(id_moneda)
  WHERE cf.id_cuenta_financiera=p_cuenta FOR UPDATE OF cf;
  IF NOT FOUND OR NOT c.activo OR NOT c.permite_ingresos OR c.fecha_cierre IS NOT NULL OR c.codigo ILIKE 'DEMO-%'
  THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta inexistente o ya desactivada.'; END IF;
  -- No cerrar contablemente ni impedir consultas históricas: retirar de nuevos cobros.
  UPDATE public.fin_cuentas_financieras SET activo=false,permite_ingresos=false,fecha_actualizacion=now()
   WHERE id_cuenta_financiera=p_cuenta;
  INSERT INTO public.fin_cuentas_receptoras_auditoria_v1(id_cuenta_financiera,id_actor,accion,codigo_cuenta,tipo_cuenta,moneda,ultimos_cuatro)
  VALUES(p_cuenta,p_actor,'DESACTIVACION_CUENTA',c.codigo,c.tipo,c.moneda,coalesce(nullif(right(c.numero_cuenta,4),''),'----'));
  cuenta:=p_cuenta;
  r:=jsonb_build_object('idCuenta',p_cuenta,'nombre',c.nombre,'desactivada',true,'auditoriaRegistrada',true);
 ELSE RAISE EXCEPTION 'DATOS_INVALIDOS|Acción de cuenta inválida.'; END IF;
 INSERT INTO sgi_finanzas_privado.cuenta_receptora_mfa_eventos_v1(id_actor,paso_totp,accion,id_cuenta,version_sesion)
 VALUES(p_actor,p_paso,p_accion,cuenta,p_version);
 RETURN r;
END $fn$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_gestionar_cuenta_mfa_v1(bigint,bigint,bigint,varchar,bigint,varchar,varchar,varchar,varchar,varchar,varchar,varchar) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_gestionar_cuenta_mfa_v1(bigint,bigint,bigint,varchar,bigint,varchar,varchar,varchar,varchar,varchar,varchar,varchar) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION public.sp_fin_crear_cuenta_receptora_v1(bigint,varchar,varchar,varchar,varchar,varchar,varchar),
 sgi_finanzas_privado.sp_fin_crear_cuenta_no_bancaria_v1(bigint,varchar,varchar,varchar,varchar,varchar,varchar) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
-- Las únicas funciones de escritura vigentes son SECURITY DEFINER; no se necesitan permisos directos.
REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON public.fin_cuentas_financieras FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
COMMIT;
