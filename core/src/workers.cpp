#include "ign/workers.hpp"

#include <algorithm>

namespace ign {

Workers::Workers(int count) {
	if (count <= 0) {
		count = std::clamp(static_cast<int>(std::thread::hardware_concurrency()) - 3, 1, 12);
	}
	for (int i = 0; i < count; ++i) {
		threads.emplace_back([this] {
			for (;;) {
				std::function<void()> work;
				{
					std::unique_lock<std::mutex> lock(mutex);
					wake.wait(lock, [this] { return ending || !queue.empty(); });
					if (ending) {
						return;
					}
					work = std::move(queue.front());
					queue.pop_front();
				}
				work();
			}
		});
	}
}

Workers::~Workers() {
	{
		const std::lock_guard<std::mutex> lock(mutex);
		ending = true;
		queue.clear();
	}
	wake.notify_all();
	for (std::thread &t : threads) {
		t.join();
	}
}

void Workers::add(std::function<void()> work) {
	{
		const std::lock_guard<std::mutex> lock(mutex);
		queue.push_back(std::move(work));
	}
	wake.notify_one();
}

} // namespace ign
