-- 336: puente temporal para el Backoffice anterior al despliegue coordinado.
-- No asigna valores económicos por defecto. Retirar el puente tras verificar todos los clientes.
BEGIN;
CREATE TABLE sgi_asesores_privado.rrhh_compatibilidad_alta(
 unico boolean PRIMARY KEY DEFAULT true CHECK(unico),
 permitir_alta_legada boolean NOT NULL DEFAULT true
);
INSERT INTO sgi_asesores_privado.rrhh_compatibilidad_alta(unico) VALUES(true);
ALTER TABLE sgi_asesores_privado.rrhh_compatibilidad_alta ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON sgi_asesores_privado.rrhh_compatibilidad_alta FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;

CREATE OR REPLACE FUNCTION sgi_asesores_privado.alta_condicion_rrhh(p_actor bigint,p_trabajador bigint,p_datos jsonb) RETURNS void
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
DECLARE t public.rrhh_trabajadores%ROWTYPE;
BEGIN
 -- Ausencia SQL (cliente anterior), no JSON null ni objeto inválido.
 IF p_datos IS NULL AND EXISTS(SELECT 1 FROM sgi_asesores_privado.rrhh_compatibilidad_alta WHERE unico AND permitir_alta_legada) THEN
  IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.create'),false) THEN RAISE EXCEPTION 'RRHH_DENEGADO|Sin permiso de alta.'; END IF;
  -- El trabajador queda pendiente de regularización y sin remuneración calculable.
  RETURN;
 END IF;
 IF NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'hr.create'),false)
 OR NOT coalesce(public.fn_usuario_tiene_permiso_seguridad(p_actor,'advisors.labor_configure'),false) THEN
  RAISE EXCEPTION 'RRHH_DENEGADO|El alta económica requiere autorización laboral.';
 END IF;
 SELECT * INTO STRICT t FROM public.rrhh_trabajadores WHERE id_trabajador=p_trabajador;
 BEGIN
  PERFORM sgi_asesores_privado.insertar_condicion_rrhh(p_actor,p_trabajador,t.fecha_ingreso,t.id_horario,'Condición inicial registrada en el alta',p_datos);
 EXCEPTION WHEN raise_exception THEN
  IF SQLERRM LIKE 'ASESOR_INVALIDO|%' THEN RAISE EXCEPTION 'RRHH_DATOS_INVALIDOS|Revise modalidad, importe y jornada.'; END IF;
  RAISE;
 END;
END $$;

CREATE OR REPLACE FUNCTION sgi_asesores_privado.proteger_condicion_integral() RETURNS trigger
 LANGUAGE plpgsql SET search_path=pg_catalog,public,pg_temp AS $$
BEGIN
 PERFORM 1 FROM public.rrhh_trabajadores WHERE id_trabajador=NEW.id_trabajador FOR UPDATE;
 IF NEW.esquema IN ('GENERAL','PERSONALIZADA') AND (
  (NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_trabajador=NEW.id_trabajador AND c.esquema IN ('GENERAL','PERSONALIZADA'))
   AND NOT EXISTS(SELECT 1 FROM sgi_asesores_privado.rrhh_compatibilidad_alta WHERE unico AND permitir_alta_legada))
  OR EXISTS(SELECT 1 FROM sgi_asesores_privado.condiciones_laborales c WHERE c.id_trabajador=NEW.id_trabajador AND c.esquema IN ('SUELDO_FIJO','SOLO_COMISION','HONORARIOS_FIJOS'))
 ) THEN RAISE EXCEPTION 'ASESOR_CONFLICTO|Utilice la remuneración del expediente laboral.'; END IF;
 RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION sgi_asesores_privado.alta_condicion_rrhh(bigint,bigint,jsonb),sgi_asesores_privado.proteger_condicion_integral() FROM PUBLIC,anon,authenticated,sigi_app_user,sgi_backend_user,service_role;
COMMIT;
