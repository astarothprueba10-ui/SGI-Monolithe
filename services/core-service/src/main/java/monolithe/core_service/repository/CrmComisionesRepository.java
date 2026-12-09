package monolithe.core_service.repository;
import lombok.RequiredArgsConstructor;
import org.springframework.jdbc.core.JdbcTemplate;
import org.springframework.stereotype.Repository;
@Repository
@RequiredArgsConstructor
public class CrmComisionesRepository {
    private final JdbcTemplate jdbcTemplate;
    public boolean tienePermiso(Long actor,String permiso){
        return Boolean.TRUE.equals(jdbcTemplate.queryForObject("SELECT public.fn_usuario_tiene_permiso_seguridad(?, ?::varchar)",Boolean.class,actor,permiso));
    }
    public String listarOperativas(Long actor){
        return jdbcTemplate.queryForObject("SELECT public.sp_asesores_comisiones_listar_v3(?)::text",String.class,actor);
    }
    public String aprobarDevengo(Long idComision,Long actor){
        return jdbcTemplate.queryForObject("SELECT public.sp_aprobar_devengo_comision(?, ?)::text",String.class,idComision,actor);
    }
}
