package monolithe.cms_service.repository;

import monolithe.cms_service.entity.CmsVisibilidadHistorial;
import org.springframework.data.jpa.repository.JpaRepository;

public interface CmsVisibilidadHistorialRepository extends JpaRepository<CmsVisibilidadHistorial, Long> {
 java.util.List<CmsVisibilidadHistorial> findAllByOrderByFechaPublicacionDescIdHistorialDesc(org.springframework.data.domain.Pageable pagina);
}
