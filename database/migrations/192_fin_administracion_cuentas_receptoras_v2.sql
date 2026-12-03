-- 192: administración reversible de cuentas receptoras. Requiere 191.
BEGIN;
ALTER TABLE public.fin_cuentas_receptoras_auditoria_v1 DROP CONSTRAINT fin_cuentas_receptoras_auditoria_v1_accion_check;
ALTER TABLE public.fin_cuentas_receptoras_auditoria_v1 ADD CONSTRAINT fin_cuentas_receptoras_auditoria_v1_accion_check CHECK(accion IN ('CREACION_CUENTA','DESACTIVACION_CUENTA','REACTIVACION_CUENTA','EDICION_CUENTA'));
ALTER TABLE public.fin_cuentas_receptoras_auditoria_v1 ADD COLUMN antes jsonb,ADD COLUMN despues jsonb,ADD COLUMN campos_modificados text[];
CREATE UNIQUE INDEX ux_fin_cuentas_receptoras_creacion_unica_v2 ON public.fin_cuentas_receptoras_auditoria_v1(id_cuenta_financiera) WHERE accion='CREACION_CUENTA';
DROP INDEX public.ux_fin_cuentas_receptoras_evento_v1;
ALTER TABLE sgi_finanzas_privado.cuenta_receptora_mfa_eventos_v1 DROP CONSTRAINT cuenta_receptora_mfa_eventos_v1_accion_check;
ALTER TABLE sgi_finanzas_privado.cuenta_receptora_mfa_eventos_v1 ADD CONSTRAINT cuenta_receptora_mfa_eventos_v1_accion_check CHECK(accion IN ('ALTA','BAJA','REACTIVAR','EDITAR'));
CREATE FUNCTION sgi_finanzas_privado.fn_fin_cuenta_con_uso_v1(p_id bigint)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
 SELECT EXISTS(SELECT 1 FROM public.fin_movimientos WHERE id_cuenta_financiera=p_id)
 OR EXISTS(SELECT 1 FROM public.fin_transferencias WHERE id_cuenta_origen=p_id OR id_cuenta_destino=p_id)
 OR EXISTS(SELECT 1 FROM public.fin_saldos_iniciales WHERE id_cuenta_financiera=p_id)
 OR EXISTS(SELECT 1 FROM public.fin_ventas_desglose_comprobantes_v1 WHERE id_cuenta_financiera=p_id)
$fn$;
CREATE FUNCTION sgi_finanzas_privado.fn_fin_cuenta_administrable_v1(p_id bigint)
RETURNS boolean LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
 SELECT EXISTS(SELECT 1 FROM public.fin_cuentas_financieras c
 JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
 WHERE c.id_cuenta_financiera=p_id AND c.fecha_cierre IS NULL AND c.codigo NOT ILIKE 'DEMO-%'
 AND t.codigo IN ('BANCO','CAJA','BILLETERA_DIGITAL')
 AND ((c.activo AND c.permite_ingresos) OR (NOT c.activo AND NOT c.permite_ingresos AND EXISTS(
 SELECT 1 FROM public.fin_cuentas_receptoras_auditoria_v1 a WHERE a.id_cuenta_financiera=p_id AND a.accion='DESACTIVACION_CUENTA'))))
$fn$;
CREATE FUNCTION sgi_finanzas_privado.fn_fin_cuenta_resumen_admin_v1(p_id bigint)
RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
 SELECT jsonb_build_object('idCuenta',c.id_cuenta_financiera,'codigo',c.codigo,'nombre',c.nombre,'banco',c.entidad_financiera,
 'titular',c.titular,'terminaEn',right(coalesce(c.numero_cuenta,''),4),'cciTerminaEn',right(coalesce(c.cci,''),4),
 'tipo',t.codigo,'idMoneda',c.id_moneda,'moneda',m.codigo,'activa',c.activo AND c.permite_ingresos,
 'tieneMovimientos',sgi_finanzas_privado.fn_fin_cuenta_con_uso_v1(c.id_cuenta_financiera),'revision',extract(epoch FROM c.fecha_actualizacion)::text)
 FROM public.fin_cuentas_financieras c JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
 JOIN public.cfg_monedas m USING(id_moneda) WHERE c.id_cuenta_financiera=p_id
$fn$;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.fn_fin_cuenta_con_uso_v1(bigint),sgi_finanzas_privado.fn_fin_cuenta_administrable_v1(bigint),
 sgi_finanzas_privado.fn_fin_cuenta_resumen_admin_v1(bigint) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;

CREATE OR REPLACE FUNCTION public.sp_fin_cuentas_venta_receptoras_v1(p_actor bigint)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'pg_catalog', 'public', 'pg_temp'
AS $function$
BEGIN
 IF NOT COALESCE(public.fn_usuario_tiene_permiso_seguridad(p_actor,'finance.view'::varchar),FALSE)
 THEN RAISE EXCEPTION 'DENEGADO|Se requiere finance.view.'; END IF;
 RETURN jsonb_build_object(
  'puedeConfigurar',public.fn_fin_gerencia_configura_cuentas_v1(p_actor),
  'administracion',CASE WHEN public.fn_fin_gerencia_configura_cuentas_v1(p_actor)
   AND coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'financing.configure'::varchar),false)
   THEN (SELECT coalesce(jsonb_agg(sgi_finanzas_privado.fn_fin_cuenta_resumen_admin_v1(c.id_cuenta_financiera) ORDER BY c.activo DESC,c.nombre),'[]'::jsonb)
   FROM public.fin_cuentas_financieras c WHERE sgi_finanzas_privado.fn_fin_cuenta_administrable_v1(c.id_cuenta_financiera))
   ELSE '[]'::jsonb END,
  'cuentas',COALESCE((
    SELECT jsonb_agg(jsonb_build_object('idCuenta',c.id_cuenta_financiera,
      'codigo',c.codigo,'nombre',c.nombre,'banco',c.entidad_financiera,
      'terminaEn',right(coalesce(c.numero_cuenta,''),4),
      'tipo',t.codigo,'idMoneda',c.id_moneda,'moneda',m.codigo)
      ORDER BY c.nombre)
    FROM public.fin_cuentas_financieras c
    JOIN public.cfg_tipos_cuenta_financiera t ON t.id_tipo_cuenta_financiera=c.id_tipo_cuenta_financiera
    JOIN public.cfg_monedas m ON m.id_moneda=c.id_moneda
    WHERE c.activo AND c.permite_ingresos AND c.fecha_cierre IS NULL
      AND c.codigo NOT ILIKE 'DEMO-%'
  ),'[]'::jsonb),
  'categorias',COALESCE((
    SELECT jsonb_agg(jsonb_build_object('codigo',c.codigo,'nombre',c.nombre) ORDER BY c.codigo)
    FROM public.fin_categorias c
    JOIN public.cfg_tipos_movimiento_financiero t ON t.id_tipo_movimiento_financiero=c.id_tipo_movimiento_financiero
    WHERE c.activo AND t.codigo='INGRESO'
      AND c.codigo IN('INGRESO_VENTA_LOTE','INGRESO_INICIAL_VENTA')
  ),'[]'::jsonb)
 );
END $function$;
CREATE FUNCTION sgi_finanzas_privado.sp_fin_gestionar_cuenta_mfa_v2(
 p_actor bigint,p_version bigint,p_paso bigint,p_accion varchar,p_cuenta bigint,
 p_tipo varchar,p_nombre varchar,p_entidad varchar,p_titular varchar,p_numero varchar,p_cci varchar,p_moneda varchar,p_revision varchar)
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO pg_catalog,public,pg_temp AS $fn$
DECLARE r jsonb; c record; cuenta bigint; anterior jsonb; posterior jsonb; evento varchar; cambios text[]; v_tipo integer; v_moneda integer; v_nombre text; v_entidad text; v_titular text; v_numero text; v_cci text; protegido boolean;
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
 -- Serializar las mutaciones de este catálogo, incluidas comprobaciones de duplicados.
 PERFORM pg_advisory_xact_lock(hashtextextended('FIN_CUENTAS_RECEPTORAS_ADMIN_V2',0));
 IF p_accion='ALTA' AND p_cuenta IS NULL THEN
  IF p_tipo='BANCO' THEN
   r:=public.sp_fin_crear_cuenta_receptora_v1(p_actor,p_nombre,p_entidad,p_titular,p_numero,p_cci,p_moneda);
  ELSIF p_tipo IN ('CAJA','BILLETERA_DIGITAL') AND p_cci IS NULL THEN
   r:=sgi_finanzas_privado.sp_fin_crear_cuenta_no_bancaria_v1(p_actor,p_tipo,p_nombre,p_entidad,p_titular,p_numero,p_moneda);
  ELSE RAISE EXCEPTION 'DATOS_INVALIDOS|Tipo de cuenta inválido.'; END IF;
  cuenta:=(r->>'idCuenta')::bigint;
 ELSIF p_accion IN ('BAJA','REACTIVAR','EDITAR') AND p_cuenta>0 THEN
  SELECT cf.*,t.codigo tipo,m.codigo moneda INTO c
  FROM public.fin_cuentas_financieras cf JOIN public.cfg_tipos_cuenta_financiera t USING(id_tipo_cuenta_financiera)
  JOIN public.cfg_monedas m USING(id_moneda)
  WHERE cf.id_cuenta_financiera=p_cuenta FOR UPDATE OF cf;
  IF NOT FOUND OR NOT sgi_finanzas_privado.fn_fin_cuenta_administrable_v1(p_cuenta)
   OR p_revision IS DISTINCT FROM extract(epoch FROM c.fecha_actualizacion)::text
  THEN RAISE EXCEPTION 'CUENTA_NO_APTA|La cuenta cambió o no está disponible. Actualice el catálogo.'; END IF;
  anterior:=sgi_finanzas_privado.fn_fin_cuenta_resumen_admin_v1(p_cuenta);
  IF p_accion='BAJA' THEN
   IF NOT c.activo OR NOT c.permite_ingresos THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta inactiva.'; END IF;
   UPDATE public.fin_cuentas_financieras SET activo=false,permite_ingresos=false,fecha_actualizacion=clock_timestamp()
   WHERE id_cuenta_financiera=p_cuenta;
   evento:='DESACTIVACION_CUENTA'; cambios:=ARRAY['activo','permite_ingresos'];
  ELSIF p_accion='REACTIVAR' THEN
   IF c.activo OR c.permite_ingresos OR NOT EXISTS(SELECT 1 FROM public.cfg_tipos_cuenta_financiera WHERE id_tipo_cuenta_financiera=c.id_tipo_cuenta_financiera AND activo)
   OR NOT EXISTS(SELECT 1 FROM public.cfg_monedas WHERE id_moneda=c.id_moneda AND activo)
   THEN RAISE EXCEPTION 'CUENTA_NO_APTA|Cuenta activa o catálogo no disponible.'; END IF;
   UPDATE public.fin_cuentas_financieras SET activo=true,permite_ingresos=true,fecha_actualizacion=clock_timestamp()
   WHERE id_cuenta_financiera=p_cuenta;
   evento:='REACTIVACION_CUENTA'; cambios:=ARRAY['activo','permite_ingresos'];
  ELSE
   v_nombre:=btrim(coalesce(p_nombre,''));
   v_entidad:=btrim(coalesce(p_entidad,''));
   v_titular:=btrim(coalesce(p_titular,''));
   IF p_tipo IS NULL OR p_tipo NOT IN ('BANCO','CAJA','BILLETERA_DIGITAL') OR p_moneda IS NULL OR p_moneda NOT IN ('PEN','USD')
     OR length(v_nombre) NOT BETWEEN 5 AND 120 OR v_nombre ~* '(demo|prueba|test)'
   THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Datos de cuenta inválidos.'; END IF;
   SELECT id_tipo_cuenta_financiera INTO v_tipo FROM public.cfg_tipos_cuenta_financiera WHERE codigo=p_tipo AND activo;
   SELECT id_moneda INTO v_moneda FROM public.cfg_monedas WHERE codigo=p_moneda AND activo;
   IF v_tipo IS NULL OR v_moneda IS NULL THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Tipo o moneda no disponibles.'; END IF;
   -- NULL conserva el identificador privado; cadena vacía de CCI lo retira explícitamente.
   IF p_tipo='CAJA' THEN v_numero:=NULL; v_cci:=NULL;
   ELSE
    v_numero:=CASE WHEN p_numero IS NULL AND p_tipo=c.tipo THEN c.numero_cuenta ELSE nullif(regexp_replace(coalesce(p_numero,''),'[[:space:]-]','','g'),'') END;
    v_cci:=CASE WHEN p_tipo<>'BANCO' THEN NULL WHEN p_cci IS NULL AND p_tipo=c.tipo THEN c.cci ELSE nullif(regexp_replace(coalesce(p_cci,''),'[[:space:]-]','','g'),'') END;
   END IF;
   protegido:=sgi_finanzas_privado.fn_fin_cuenta_con_uso_v1(p_cuenta);
   IF protegido AND (v_tipo IS DISTINCT FROM c.id_tipo_cuenta_financiera OR v_moneda IS DISTINCT FROM c.id_moneda
    OR v_entidad IS DISTINCT FROM coalesce(c.entidad_financiera,'') OR v_titular IS DISTINCT FROM coalesce(c.titular,'')
    OR v_numero IS DISTINCT FROM c.numero_cuenta OR v_cci IS DISTINCT FROM c.cci)
   THEN RAISE EXCEPTION 'CUENTA_CON_MOVIMIENTOS|Solo puede modificar el nombre identificador.'; END IF;
   IF NOT protegido THEN
    IF length(v_entidad) NOT BETWEEN 3 AND 120 OR length(v_titular) NOT BETWEEN 5 AND 180
     OR v_entidad ~* '(demo|prueba|test)' OR v_titular ~* '(demo|prueba|test)'
     OR (p_tipo='BANCO' AND (coalesce(v_numero,'') !~ '^[0-9]{8,30}$' OR (v_cci IS NOT NULL AND v_cci !~ '^[0-9]{20}$')))
     OR (p_tipo='BILLETERA_DIGITAL' AND (p_moneda<>'PEN' OR lower(v_entidad)<>'yape / plin' OR coalesce(v_numero,'') !~ '^9[0-9]{8}$'))
     OR coalesce(v_numero,'') ~ '^([0-9])\1+$' OR coalesce(v_cci,'') ~ '^([0-9])\1+$'
    THEN RAISE EXCEPTION 'DATOS_INVALIDOS|Identificación, titular o número inválidos.'; END IF;
    IF EXISTS(SELECT 1 FROM public.fin_cuentas_financieras x WHERE x.id_cuenta_financiera<>p_cuenta AND (
     (v_numero IS NOT NULL AND regexp_replace(coalesce(x.numero_cuenta,''),'[[:space:]-]','','g')=v_numero)
     OR (v_cci IS NOT NULL AND regexp_replace(coalesce(x.cci,''),'[[:space:]-]','','g')=v_cci)
     OR (p_tipo='CAJA' AND x.id_tipo_cuenta_financiera=v_tipo AND x.id_moneda=v_moneda
       AND lower(x.nombre)=lower(v_nombre) AND lower(coalesce(x.entidad_financiera,''))=lower(v_entidad))))
    THEN RAISE EXCEPTION 'CUENTA_EXISTENTE|La cuenta o CCI ya están registrados.'; END IF;
   END IF;
   IF p_tipo='CAJA' AND EXISTS(SELECT 1 FROM public.fin_cuentas_financieras x WHERE x.id_cuenta_financiera<>p_cuenta
    AND x.id_tipo_cuenta_financiera=v_tipo AND x.id_moneda=v_moneda AND lower(x.nombre)=lower(v_nombre)
    AND lower(coalesce(x.entidad_financiera,''))=lower(v_entidad))
   THEN RAISE EXCEPTION 'CUENTA_EXISTENTE|Ya existe una caja con ese nombre y ubicación.'; END IF;
   cambios:=array_remove(ARRAY[
    CASE WHEN v_nombre IS DISTINCT FROM c.nombre THEN 'nombre' END,
    CASE WHEN v_tipo IS DISTINCT FROM c.id_tipo_cuenta_financiera THEN 'tipo' END,
    CASE WHEN v_moneda IS DISTINCT FROM c.id_moneda THEN 'moneda' END,
    CASE WHEN v_entidad IS DISTINCT FROM coalesce(c.entidad_financiera,'') THEN 'entidad' END,
    CASE WHEN v_titular IS DISTINCT FROM coalesce(c.titular,'') THEN 'titular' END,
    CASE WHEN v_numero IS DISTINCT FROM c.numero_cuenta THEN 'numero' END,
    CASE WHEN v_cci IS DISTINCT FROM c.cci THEN 'cci' END],NULL);
   IF cardinality(cambios)=0 THEN RAISE EXCEPTION 'DATOS_INVALIDOS|No hay cambios que guardar.'; END IF;
   IF protegido THEN
    UPDATE public.fin_cuentas_financieras SET nombre=v_nombre,fecha_actualizacion=clock_timestamp() WHERE id_cuenta_financiera=p_cuenta;
   ELSE
    UPDATE public.fin_cuentas_financieras SET nombre=v_nombre,id_tipo_cuenta_financiera=v_tipo,id_moneda=v_moneda,
     entidad_financiera=v_entidad,titular=v_titular,numero_cuenta=v_numero,cci=v_cci,fecha_actualizacion=clock_timestamp()
    WHERE id_cuenta_financiera=p_cuenta;
   END IF;
   evento:='EDICION_CUENTA';
  END IF;
  posterior:=sgi_finanzas_privado.fn_fin_cuenta_resumen_admin_v1(p_cuenta);
  INSERT INTO public.fin_cuentas_receptoras_auditoria_v1(id_cuenta_financiera,id_actor,accion,codigo_cuenta,tipo_cuenta,moneda,ultimos_cuatro,antes,despues,campos_modificados)
  VALUES(p_cuenta,p_actor,evento,c.codigo,posterior->>'tipo',posterior->>'moneda',coalesce(nullif(posterior->>'terminaEn',''),'----'),anterior,posterior,cambios);
  cuenta:=p_cuenta;
  r:=jsonb_build_object('idCuenta',p_cuenta,'nombre',posterior->>'nombre','activa',(posterior->>'activa')::boolean,
    'desactivada',p_accion='BAJA','auditoriaRegistrada',true);
 ELSE RAISE EXCEPTION 'DATOS_INVALIDOS|Acción de cuenta inválida.'; END IF;
 INSERT INTO sgi_finanzas_privado.cuenta_receptora_mfa_eventos_v1(id_actor,paso_totp,accion,id_cuenta,version_sesion)
 VALUES(p_actor,p_paso,p_accion,cuenta,p_version);
 RETURN r;
END $fn$;

REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_gestionar_cuenta_mfa_v2(bigint,bigint,bigint,varchar,bigint,varchar,varchar,varchar,varchar,varchar,varchar,varchar,varchar) FROM PUBLIC,anon,authenticated,service_role;
GRANT EXECUTE ON FUNCTION sgi_finanzas_privado.sp_fin_gestionar_cuenta_mfa_v2(bigint,bigint,bigint,varchar,bigint,varchar,varchar,varchar,varchar,varchar,varchar,varchar,varchar) TO sigi_app_user,sgi_backend_user;
REVOKE ALL ON FUNCTION sgi_finanzas_privado.sp_fin_gestionar_cuenta_mfa_v1(bigint,bigint,bigint,varchar,bigint,varchar,varchar,varchar,varchar,varchar,varchar,varchar) FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
-- La auditoría no puede ser fabricada o alterada por los roles de aplicación.
REVOKE INSERT,UPDATE,DELETE,TRUNCATE ON public.fin_cuentas_receptoras_auditoria_v1 FROM PUBLIC,anon,authenticated,service_role,sigi_app_user,sgi_backend_user;
COMMIT;
