/*
 * simple_service.hh
 *
 *  Created on: Aug 23, 2018
 *      Author: N.S. Oblath
 */

#ifndef DRIPLINECPP_EXAMPLES_SIMPLE_SERVICE_HH_
#define DRIPLINECPP_EXAMPLES_SIMPLE_SERVICE_HH_

#include "service.hh"

#include "param.hh"

#include <mutex>

namespace dripline
{

    /*!
     @class simple_service
     @brief An example service that stores a single value

     @details
     An OP_SET request stores the first entry of the request's `values` array; an OP_GET request
     replies with that stored value in the `value` field of the reply payload.  Holding the value
     is what makes the get/set round trip observable, which the integration tests rely on.
    */
    class DRIPLINE_EXAMPLES_API simple_service : public service
    {
        public:
            simple_service( const scarab::param_node& a_config, const scarab::authentication& a_auth );
            virtual ~simple_service();

            void execute();

            virtual reply_ptr_t do_run_request( const request_ptr_t a_request );
            virtual reply_ptr_t do_get_request( const request_ptr_t a_request );
            virtual reply_ptr_t do_set_request( const request_ptr_t a_request );
            virtual reply_ptr_t do_cmd_request( const request_ptr_t a_request );

            /// The value most recently stored by an OP_SET request; a null param until the first set
            mv_referrable( scarab::param_ptr_t, value );

            mv_accessible( int, return );

        private:
            /// Requests are dispatched on the rmqcpp thread pool, so the handlers can run concurrently
            mutable std::mutex f_value_mutex;
    };

    inline reply_ptr_t simple_service::do_run_request( const request_ptr_t a_request )
    {
        return a_request->reply( dl_success(), "Congrats, you performed an OP_RUN" );
    }

} /* namespace dripline */

#endif /* DRIPLINECPP_EXAMPLES_SIMPLE_SERVICE_HH_ */
