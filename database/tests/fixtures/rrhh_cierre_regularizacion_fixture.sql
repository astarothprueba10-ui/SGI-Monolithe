-- Solo CI: regulariza los expedientes de la fixture antes de cerrar la transición.
DO $$
DECLARE t record;
BEGIN
 FOR t IN SELECT id_trabajador FROM public.rrhh_trabajadores WHERE NOT requiere_vigencia_contractual LOOP
  PERFORM public.fn_rrhh_registrar_contrato(1,t.id_trabajador,'DETERMINADO',rrhh_contratos_privado.hoy()-30,rrhh_contratos_privado.hoy()+30,'Fixture de CI');
 END LOOP;
END $$;
