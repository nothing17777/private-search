from collections import OrderedDict

class LRUCache:
    # Evicts the least recently used entry once the capacity is exceeded.
    def __init__(self, capacity):
        self.capacity = capacity
        self.data = OrderedDict()

    def put(self, key, value):
        self.data[key] = value
        self.data.move_to_end(key)
        if len(self.data) > self.capacity:
            self.data.popitem(last=False)
