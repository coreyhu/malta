import os
import time
import threading
from glob import glob
import inspect
from typing import List

import pyarrow as pa
import pyarrow.flight as flight

from malta import DATA_SERVER_HOST, DATA_SERVER_PORT, DATA_REPO_URI
from kaptik.utils import deserialize, serialize

FILE_EXT = ".arrow"


def get_dataset_path(repo_path: str, ds_name: str) -> str:
    ds_name += FILE_EXT
    ds_path = f"{repo_path}/{ds_name}"
    assert os.path.isfile(ds_path)
    return ds_path


# @cache
def get_table_from_ds_name(repo_path: str, ds_name: str) -> pa.Table:
    ds_path = get_dataset_path(repo_path, ds_name)
    with pa.memory_map(ds_path, 'rb') as source:
        table = pa.ipc.RecordBatchFileReader(source).read_all()
    return table


class FlightServer(flight.FlightServerBase):

    def __init__(
        self,
        port: int = None,
        data_repo: str = None,
        memory_map: bool = True,
        **kwargs
    ):
        port = port or DATA_SERVER_PORT
        location = f"grpc://{DATA_SERVER_HOST}:{port}"

        super().__init__(location, **kwargs)
        self._location = location
        self._memory_map = memory_map

        self._data_repo = data_repo or DATA_REPO_URI

        print(f"Starting server: {self._location}")
        print(f"Data Repo path: {self._data_repo}")
        print([f for f in self._get_flight_names()])

    def _get_dataset_path(self, ds_name: str) -> str:
        return get_dataset_path(repo_path=self._data_repo, ds_name=ds_name)

    def _get_table_from_ds_name(self, ds_name: str) -> pa.Table:
        # Return val
        return get_table_from_ds_name(
            repo_path=self._data_repo, ds_name=ds_name
        )

    def _make_flight_info(self, ds_name: str):
        ds_path = self._get_dataset_path(ds_name)
        table = self._get_table_from_ds_name(ds_name)

        schema = table.schema
        descriptor = flight.FlightDescriptor.for_path(ds_path)
        endpoints = [
            flight.FlightEndpoint(ticket=ds_name, locations=[self._location])
        ]
        return flight.FlightInfo(
            schema, descriptor, endpoints, table.num_rows, table.nbytes
        )

    def _get_flight_names(self):
        return [
            file_info.split("/")[-1][:-len(FILE_EXT)]
            for file_info in glob(self._data_repo + "/*" + FILE_EXT)
        ]

    def list_flights(self, context, criteria):
        print("Listing flights")
        for ds_name in self._get_flight_names():
            yield self._make_flight_info(ds_name)

    def get_flight_info(self, context, descriptor: flight.FlightDescriptor):
        # NOTE: Don't use deserialize here
        # FlightDescriptor.for_path() automatically serializes with path.encode("utf-8")
        ds_name = descriptor.path[0].decode("utf-8")
        return self._make_flight_info(ds_name)

    def do_put(
        self, context, descriptor: flight.FlightDescriptor, reader, writer
    ):
        raise NotImplementedError("do_put not currently supported")

    def do_get(self, context, ticket: flight.Ticket):
        request = deserialize(ticket.ticket)
        ds_name = request['ds_name']
        batch_size = request['batch_size']
        print(f"Getting Dataset {ds_name} (Streaming)")
        # Stream data from a file
        table = self._get_table_from_ds_name(ds_name)
        return flight.RecordBatchStream(table.to_reader(batch_size))

    @property
    def server_actions(self):
        return [
            self.get_records, self.get_slice, self.server_shutdown,
            self.get_head
        ]

    def list_actions(self, context):
        return [
            (fn.__name__, inspect.getdoc(fn))
            for fn in self.server_actions.items()
        ]

    def do_action(self, context, action: flight.Action):
        fn_map = {fn.__name__: fn for fn in self.server_actions}

        try:
            fn = fn_map[action.type]
        except KeyError:
            raise NotImplementedError(f"Unknown action type: {action.type}")

        try:
            kwargs = deserialize(action.body.to_pybytes())
            if kwargs is None:
                kwargs = {}
        except Exception:
            raise ValueError(f"Unable to deserialize input.")

        resp = fn(**kwargs)
        if resp is not None:
            yield flight.Result(serialize(resp))

    def get_head(self, ds_name: str, n_records: int = 100) -> pa.Table:
        """Take the first `n_records` of dataset `ds_name`

        Args:
            ds_name (str): Name of the dataset
            n_records (int, optional): The number of records to export in the toy sample. Defaults to 100

        Returns:
            pa.Table: Subset of total dataset sampled
        """
        print("Getting Table Head")
        table = self._get_table_from_ds_name(ds_name)
        return table.slice(offset=0, length=n_records)

    def get_slice(self, ds_name: str, start: int, stop: int) -> pa.Table:
        """Get slice of dataset

        Args:
            ds_name (str): Name of dataset to index
            start (int): Start index of slice
            stop (int): Ending index of slice

        Returns:
            pa.Table: Subset of total dataset representing sliced rows
        """
        assert start < stop
        table = self._get_table_from_ds_name(ds_name)
        return table.slice(start, stop - start)

    def get_records(self, ds_name: str, record_idxs: List[int]) -> pa.Table:
        """Index records from a dataset.

        Args:
            ds_name (str): Name of dataset to index
            record_idxs (List[int]): List of indices

        Returns:
            pa.Table: Subset of total dataset representing indexed rows
        """
        print(f"Dataset {ds_name}: Getting Records {record_idxs}")
        table = self._get_table_from_ds_name(ds_name)

        # TODO: don't use table.take(): see https://issues.apache.org/jira/browse/ARROW-9773
        return pa.concat_tables([table.slice(idx, 1) for idx in record_idxs])

    def server_shutdown(self):
        """Safe shutdown after brief delay
        """

        def shutdown_helper():
            print("Server is shutting down...")
            time.sleep(2)
            self.shutdown()

        threading.Thread(target=shutdown_helper).start()
        return True
